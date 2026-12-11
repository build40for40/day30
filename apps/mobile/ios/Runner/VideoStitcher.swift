import AVFoundation
import CoreImage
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
    if call.method == "stillVideo" {
      handleStill(call, result: result)
      return
    }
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

  private func handleStill(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let args = call.arguments as? [String: Any],
      let path = args["path"] as? String,
      let output = args["outputPath"] as? String,
      let duration = (args["durationMs"] as? NSNumber)?.int64Value,
      duration > 0
    else {
      result(Self.flutterError(StitchError.badArguments))
      return
    }
    Task { @MainActor in
      do {
        try await Self.writeStill(
          from: URL(fileURLWithPath: path), to: URL(fileURLWithPath: output), durationMs: duration)
        result(output)
      } catch {
        result(Self.flutterError(error))
      }
    }
  }

  private static func writeStill(from source: URL, to output: URL, durationMs: Int64) async throws {
    guard
      let image = CIImage(contentsOf: source, options: [.applyOrientationProperty: true]),
      image.extent.width > 0, image.extent.height > 0
    else { throw StitchError.exportFailed(nil) }

    let width = Int(renderSize.width)
    let height = Int(renderSize.height)
    let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
      ])
    let frames = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
      ])
    guard writer.canAdd(input) else { throw StitchError.exportFailed(nil) }
    writer.add(input)
    guard writer.startWriting() else { throw StitchError.exportFailed(writer.error) }
    defer {
      if writer.status == .writing { writer.cancelWriting() }
    }
    writer.startSession(atSourceTime: .zero)

    guard let pool = frames.pixelBufferPool else { throw StitchError.exportFailed(writer.error) }
    var buffer: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
      let buffer
    else { throw StitchError.exportFailed(nil) }
    let bounds = CGRect(origin: .zero, size: renderSize)
    let upright = image.transformed(
      by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    let still = upright.transformed(by: fill(image.extent.size, .identity))
    CIContext().render(
      still.composited(over: CIImage(color: .black)).cropped(to: bounds), to: buffer,
      bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())

    let duration = CMTime(value: durationMs, timescale: 1000)
    var frame: Int64 = 0
    while CMTime(value: frame, timescale: 30) < duration {
      let deadline = ProcessInfo.processInfo.systemUptime + 10
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing, ProcessInfo.processInfo.systemUptime < deadline else {
          throw StitchError.exportFailed(writer.error)
        }
        try await Task.sleep(nanoseconds: 5_000_000)
      }
      guard frames.append(buffer, withPresentationTime: CMTime(value: frame, timescale: 30))
      else { throw StitchError.exportFailed(writer.error) }
      frame += 1
    }
    writer.endSession(atSourceTime: duration)
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw StitchError.exportFailed(writer.error) }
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
