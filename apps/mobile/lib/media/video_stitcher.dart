import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// One take to join: the video file and how much of it to keep, from its
/// start. A null [duration], or one longer than the take, keeps all of it.
class StitchClip {
  const StitchClip({required this.path, this.duration});

  final String path;
  final Duration? duration;
}

class StitchException implements Exception {
  const StitchException(this.message);

  final String message;

  @override
  String toString() => 'StitchException: $message';
}

/// Joins takes into one 1080 by 1920 H.264 MP4 at 30fps, each cropped to
/// fill the frame.
abstract interface class VideoStitcher {
  /// Writes the video to [outputPath], replacing any file there.
  /// [onProgress] gets fractions from 0 to 1. Throws [StitchException].
  Future<File> stitch(
    List<StitchClip> clips,
    String outputPath, {
    bool withAudio = true,
    void Function(double fraction)? onProgress,
  });
}

/// AVFoundation on iOS and Media3 Transformer on Android, over
/// [channelName].
class MethodChannelVideoStitcher implements VideoStitcher {
  MethodChannelVideoStitcher({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_onCall);
  }

  static const channelName = 'day30/video_stitcher';

  /// One for the whole app, since it owns the channel's handler.
  static final shared = MethodChannelVideoStitcher();

  final MethodChannel _channel;
  final _listeners = <int, void Function(double)>{};
  int _nextId = 0;

  /// Encodes a still photo to the same video format as a joined set of takes.
  Future<File> stillVideo(
    String imagePath,
    String outputPath, {
    required Duration duration,
  }) async {
    try {
      final path = await _channel.invokeMethod<String>('stillVideo', {
        'path': imagePath,
        'outputPath': outputPath,
        'durationMs': duration.inMilliseconds,
      });
      if (path == null) throw const StitchException('The photo did not save');
      return File(path);
    } on PlatformException catch (e) {
      throw StitchException(e.message ?? e.code);
    }
  }

  @override
  Future<File> stitch(
    List<StitchClip> clips,
    String outputPath, {
    bool withAudio = true,
    void Function(double fraction)? onProgress,
  }) async {
    if (clips.isEmpty) throw const StitchException('No clips to stitch');
    final id = _nextId++;
    if (onProgress != null) _listeners[id] = onProgress;
    try {
      final path = await _channel.invokeMethod<String>('stitch', {
        'id': id,
        'clips': [
          for (final clip in clips)
            {
              'path': clip.path,
              'seconds': clip.duration == null
                  ? null
                  : clip.duration!.inMicroseconds /
                        Duration.microsecondsPerSecond,
            },
        ],
        'outputPath': outputPath,
        'withAudio': withAudio,
      });
      return File(path ?? outputPath);
    } on PlatformException catch (e) {
      throw StitchException(e.message ?? e.code);
    } finally {
      _listeners.remove(id);
    }
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'progress') return;
    final args = call.arguments as Map<Object?, Object?>;
    final fraction = (args['fraction'] as num).toDouble();
    _listeners[args['id'] as int]?.call(fraction.clamp(0, 1));
  }
}
