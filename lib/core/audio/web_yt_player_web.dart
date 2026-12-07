import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';

@JS('gmYtPlayer.load')
external void _ytLoad(String videoId, double startSeconds);

@JS('gmYtPlayer.play')
external void _ytPlay();

@JS('gmYtPlayer.pause')
external void _ytPause();

@JS('gmYtPlayer.stop')
external void _ytStop();

@JS('gmYtPlayer.seekTo')
external void _ytSeekTo(double seconds);

@JS('gmYtPlayer.getSnapshot')
external String _ytGetSnapshot();

/// Web YouTube IFrame Player bridge used on `kIsWeb` to play audio from the user's browser IP.
class WebYtPlayer {
  WebYtPlayer._();

  /// Shared singleton instance.
  static final WebYtPlayer instance = WebYtPlayer._();

  Timer? _pollTimer;
  int _lastState = -1;
  int _lastError = 0;

  void Function(Duration pos, Duration dur)? _onProgress;
  void Function(bool isPlaying, bool isBuffering)? _onState;
  VoidCallback? _onEnded;
  void Function(int errorCode)? _onError;

  /// Configures playback state and progress callbacks and starts polling.
  void configure({
    required void Function(Duration pos, Duration dur) onProgress,
    required void Function(bool isPlaying, bool isBuffering) onState,
    required VoidCallback onEnded,
    required void Function(int errorCode) onError,
  }) {
    _onProgress = onProgress;
    _onState = onState;
    _onEnded = onEnded;
    _onError = onError;

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 400), (_) {
      _tick();
    });
  }

  /// Loads and plays [videoId] starting at [startAt].
  void loadAndPlay(String videoId, {Duration? startAt}) {
    _lastError = 0;
    _lastState = 3;
    _ytLoad(videoId, (startAt?.inMilliseconds ?? 0) / 1000.0);
  }

  /// Resumes playback.
  void play() => _ytPlay();

  /// Pauses playback.
  void pause() => _ytPause();

  /// Stops playback.
  void stop() {
    _lastState = -1;
    _ytStop();
  }

  /// Seeks to [target].
  void seekTo(Duration target) {
    _ytSeekTo(target.inMilliseconds / 1000.0);
  }

  void _tick() {
    try {
      final List<String> parts = _ytGetSnapshot().split('|');
      if (parts.length < 4) return;
      final int state = int.tryParse(parts[0]) ?? -1;
      final int posMs = int.tryParse(parts[1]) ?? 0;
      final int durMs = int.tryParse(parts[2]) ?? 0;
      final int errCode = int.tryParse(parts[3]) ?? 0;

      if (errCode != 0 && errCode != _lastError) {
        _lastError = errCode;
        _onError?.call(errCode);
      }

      if (state == 1 || state == 2 || state == 3) {
        _onProgress?.call(
          Duration(milliseconds: posMs),
          Duration(milliseconds: durMs),
        );
      }

      if (state != _lastState) {
        _lastState = state;
        if (state == 0) {
          _onEnded?.call();
        } else if (state == 1) {
          _onState?.call(true, false);
        } else if (state == 2) {
          _onState?.call(false, false);
        } else if (state == 3) {
          _onState?.call(false, true);
        }
      }
    } catch (_) {}
  }
}
