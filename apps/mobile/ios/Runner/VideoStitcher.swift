import AVFoundation
import Flutter

/// Joins takes into one 1080 by 1920 H.264 MP4 at 30fps for the Dart
/// `MethodChannelVideoStitcher`.
final class VideoStitcher {
  static let channelName = "day30/video_stitcher"
  static let renderSize = CGSize(width: 1080, height: 1920)

  private let channel: FlutterMethodChannel

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let stitcher = VideoStitcher(channel: channel)
    channel.setMethodCallHandler { call, result in stitcher.handle(call, result: result) }
  }

  private struct Clip {
    let url: URL
    let seconds: Double?
  }

  private enum StitchError: LocalizedError {
    case badArguments
    case noVideo(String)
    case exportFailed(Error?)

    var errorDescription: String? {
      switch self {
      case .badArguments: return "The stitch call's arguments didn't make sense"
      case .noVideo(let path): return "No video track in \(path)"
      case .exportFailed(let error): return error?.localizedDescription ?? "The export failed"
      }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "stitch" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard
      let args = call.arguments as? [String: Any],
      let id = args["id"] as? Int,
      let rawClips = args["clips"] as? [[String: Any]],
      let outputPath = args["outputPath"] as? String
    else {
      result(Self.flutterError(StitchError.badArguments))
      return
    }
    let clips = rawClips.compactMap { raw -> Clip? in
      guard let path = raw["path"] as? String else { return nil }
      return Clip(url: URL(fileURLWithPath: path), seconds: (raw["seconds"] as? NSNumber)?.doubleValue)
    }
    guard clips.count == rawClips.count else {
      result(Self.flutterError(StitchError.badArguments))
      return
    }
    let withAudio = args["withAudio"] as? Bool ?? true
    Task { @MainActor in
      do {
        try await self.stitch(
          clips, to: URL(fileURLWithPath: outputPath), withAudio: withAudio,
          onProgress: { fraction in
            self.channel.invokeMethod("progress", arguments: ["id": id, "fraction": fraction])
          })
        result(outputPath)
      } catch {
        result(Self.flutterError(error))
      }
    }
  }

  @MainActor
  private func stitch(
    _ clips: [Clip], to output: URL, withAudio: Bool, onProgress: @escaping (Double) -> Void
  ) async throws {
    guard !clips.isEmpty else { throw StitchError.badArguments }
    let composition = AVMutableComposition()
    guard
      let videoTrack = composition.addMutableTrack(
        withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { throw StitchError.exportFailed(nil) }
    let audioTrack =
      withAudio
      ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
      : nil

    var instructions: [AVMutableVideoCompositionInstruction] = []
    var cursor = CMTime.zero
    for clip in clips {
      let asset = AVURLAsset(url: clip.url)
      guard let source = try await asset.loadTracks(withMediaType: .video).first else {
        throw StitchError.noVideo(clip.url.lastPathComponent)
      }
      let (sourceRange, naturalSize, preferredTransform) = try await source.load(
        .timeRange, .naturalSize, .preferredTransform)

      var keep = sourceRange.duration
      if let seconds = clip.seconds {
        keep = CMTimeMinimum(keep, CMTime(seconds: seconds, preferredTimescale: 600))
      }
      let range = CMTimeRange(start: sourceRange.start, duration: keep)
      try videoTrack.insertTimeRange(range, of: source, at: cursor)

      if let audioTrack, let audio = try await asset.loadTracks(withMediaType: .audio).first {
        let audioRange = range.intersection(try await audio.load(.timeRange))
        if !audioRange.isEmpty {
          try audioTrack.insertTimeRange(
            audioRange, of: audio, at: cursor + (audioRange.start - range.start))
        }
      }

      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
      layer.setTransform(Self.fill(naturalSize, preferredTransform), at: cursor)
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = CMTimeRange(start: cursor, duration: keep)
      instruction.layerInstructions = [layer]
      instructions.append(instruction)
      cursor = cursor + keep
    }

    if let last = instructions.last {
      last.timeRange = CMTimeRange(
        start: last.timeRange.start, end: CMTimeMaximum(cursor, composition.duration))
    }

    let videoComposition = AVMutableVideoComposition()
    videoComposition.renderSize = Self.renderSize
    videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
    videoComposition.instructions = instructions
    videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

    guard
      let export = AVAssetExportSession(
        asset: composition, presetName: AVAssetExportPresetHighestQuality)
    else { throw StitchError.exportFailed(nil) }
    try? FileManager.default.removeItem(at: output)
    export.outputURL = output
    export.outputFileType = .mp4
    export.videoComposition = videoComposition
    export.shouldOptimizeForNetworkUse = true

    let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
      onProgress(Double(export.progress))
    }
    defer { timer.invalidate() }
    await withCheckedContinuation { continuation in
      export.exportAsynchronously { continuation.resume() }
    }
    guard export.status == .completed else { throw StitchError.exportFailed(export.error) }
    onProgress(1)
  }

  /// Turns the take upright, then scales it to cover the frame and centres
  /// it, so the edges that don't fit are cropped.
  private static func fill(_ naturalSize: CGSize, _ preferred: CGAffineTransform)
    -> CGAffineTransform
  {
    let upright = CGRect(origin: .zero, size: naturalSize).applying(preferred)
    let scale = max(renderSize.width / upright.width, renderSize.height / upright.height)
    return
      preferred
      .concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(
        CGAffineTransform(
          translationX: (renderSize.width - upright.width * scale) / 2,
          y: (renderSize.height - upright.height * scale) / 2))
  }

  private static func flutterError(_ error: Error) -> FlutterError {
    FlutterError(code: "stitch_failed", message: error.localizedDescription, details: nil)
  }
}
