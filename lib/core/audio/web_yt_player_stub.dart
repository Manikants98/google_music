import 'package:flutter/foundation.dart';

/// No-op stub for non-Web platforms; native platforms use `just_audio`.
class WebYtPlayer {
  WebYtPlayer._();

  /// Shared singleton instance.
  static final WebYtPlayer instance = WebYtPlayer._();

  /// Configures playback state and progress callbacks.
  void configure({
    required void Function(Duration pos, Duration dur) onProgress,
    required void Function(bool isPlaying, bool isBuffering) onState,
    required VoidCallback onEnded,
    required void Function(int errorCode) onError,
  }) {}

  /// Loads and plays [videoId] starting at [startAt].
  void loadAndPlay(String videoId, {Duration? startAt}) {}

  /// Resumes playback.
  void play() {}

  /// Pauses playback.
  void pause() {}

  /// Stops playback.
  void stop() {}

  /// Seeks to [target].
  void seekTo(Duration target) {}
}
