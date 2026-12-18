import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Resolves direct playable YouTube stream URLs using an offscreen Chromium
/// WebView when native Innertube clients hit bot-check or 403 walls.
class WebViewStreamResolver extends ChangeNotifier {
  WebViewStreamResolver._();

  /// Singleton instance.
  static final WebViewStreamResolver instance = WebViewStreamResolver._();

  static const String _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  WebViewController? _controller;
  Completer<String?>? _pendingCompleter;
  int _activeRequestId = 0;
  String? _lastError;

  /// Latest error message from WebView resolution, if any.
  String? get lastError => _lastError;

  /// Returns an invisible 1x1 host widget so Android's WebView executes JS and media pipelines.
  Widget hostWidget() {
    return ListenableBuilder(
      listenable: this,
      builder: (BuildContext context, _) {
        final controller = _controller;
        if (controller == null) return const SizedBox.shrink();
        return Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: IgnorePointer(
            child: Opacity(
              opacity: 0.01,
              child: WebViewWidget(controller: controller),
            ),
          ),
        );
      },
    );
  }

  bool _ensureController() {
    if (_controller != null) return false;
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_mobileUserAgent)
      ..addJavaScriptChannel(
        'StreamResolver',
        onMessageReceived: (JavaScriptMessage msg) {
          final text = msg.message;
          final completer = _pendingCompleter;
          if (completer == null || completer.isCompleted) return;
          if (text.startsWith('URL:')) {
            final url = text.substring(4).trim();
            if (url.isNotEmpty) {
              _lastError = null;
              completer.complete(url);
            }
          } else if (text.startsWith('ERR:')) {
            _lastError = text.substring(4).trim();
            completer.complete(null);
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) => _injectResolverScript(),
          onPageFinished: (_) => _injectResolverScript(),
        ),
      );
    _controller = ctrl;
    notifyListeners();
    return true;
  }

  Future<void> _injectResolverScript() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      await ctrl.runJavaScript('''
        (function() {
          try {
            Object.defineProperty(window, 'MediaSource', {
              get: function() { return undefined; },
              configurable: true
            });
            Object.defineProperty(window, 'ManagedMediaSource', {
              get: function() { return undefined; },
              configurable: true
            });
          } catch (e) {}
          if (window.__gmPolling) return;
          window.__gmPolling = true;
          var tries = 0;
          var iv = setInterval(function() {
            tries++;
            var v = document.querySelector('video');
            if (v && v.src && v.src.indexOf('googlevideo.com/videoplayback') !== -1) {
              clearInterval(iv);
              var url = v.src;
              try {
                v.pause();
                v.muted = true;
                v.removeAttribute('src');
                v.load();
              } catch (e) {}
              StreamResolver.postMessage('URL:' + url);
              return;
            }
            try {
              var pr = window.ytInitialPlayerResponse;
              if (pr && pr.streamingData) {
                var fmts = (pr.streamingData.adaptiveFormats || []).concat(pr.streamingData.formats || []);
                for (var i = 0; i < fmts.length; i++) {
                  var f = fmts[i];
                  if (f && f.url && f.mimeType && f.mimeType.indexOf('audio/') === 0 && f.url.indexOf('googlevideo.com/videoplayback') !== -1) {
                    clearInterval(iv);
                    StreamResolver.postMessage('URL:' + f.url);
                    return;
                  }
                }
                for (var j = 0; j < fmts.length; j++) {
                  var mf = fmts[j];
                  if (mf && mf.url && mf.url.indexOf('googlevideo.com/videoplayback') !== -1) {
                    clearInterval(iv);
                    StreamResolver.postMessage('URL:' + mf.url);
                    return;
                  }
                }
              }
            } catch (e) {}
            if (tries === 4 || tries === 12 || tries === 24) {
              try {
                if (v && v.paused) {
                  v.muted = true;
                  v.play().catch(function() {});
                }
                var playBtn = document.querySelector('.ytp-large-play-button, button[aria-label="Play"]');
                if (playBtn) playBtn.click();
              } catch (e) {}
            }
            var bodyText = document.body ? (document.body.innerText || '') : '';
            if (bodyText.indexOf('Sign in to confirm') !== -1) {
              clearInterval(iv);
              StreamResolver.postMessage('ERR:LOGIN_REQUIRED');
              return;
            }
            if (tries > 75) {
              clearInterval(iv);
              StreamResolver.postMessage('ERR:TIMEOUT');
            }
          }, 250);
        })();
      ''');
    } catch (_) {}
  }

  /// Loads [videoId] in the offscreen WebView with MSE disabled so YouTube
  /// resolves a direct progressive `googlevideo.com/videoplayback` URL.
  Future<String?> resolveStreamUrl(String videoId) async {
    if (kIsWeb || videoId.isEmpty) return null;
    _lastError = null;
    if (_pendingCompleter != null && !_pendingCompleter!.isCompleted) {
      _pendingCompleter!.complete(null);
    }

    final bool created = _ensureController();
    if (created) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final int myRequestId = ++_activeRequestId;
    final completer = Completer<String?>();
    _pendingCompleter = completer;

    try {
      await _controller!.loadRequest(
        Uri.parse('https://m.youtube.com/watch?v=$videoId'),
      );
      return await completer.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          _lastError = 'WebView stream resolution timed out';
          return null;
        },
      );
    } catch (e) {
      _lastError = e.toString();
      _controller = null;
      notifyListeners();
      return null;
    } finally {
      if (_pendingCompleter == completer) {
        _pendingCompleter = null;
      }
      if (_activeRequestId == myRequestId) {
        try {
          await _controller?.loadRequest(Uri.parse('about:blank'));
        } catch (_) {}
      }
    }
  }
}
