import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:youtube_explode_dart/js_challenge.dart';

/// Cached YouTube BotGuard Proof-of-Origin session.
class PoTokenSession {
  final String poToken;
  final String visitorData;
  final DateTime fetchedAt;

  const PoTokenSession({
    required this.poToken,
    required this.visitorData,
    required this.fetchedAt,
  });

  bool get isValid =>
      poToken.isNotEmpty &&
      DateTime.now().difference(fetchedAt).inHours < 3;
}

/// Manages a headless [WebViewController] to mint YouTube BotGuard PO tokens
/// and execute `youtube_explode_dart` EJS challenge scripts on iOS & Android.
class PoTokenService {
  static final PoTokenService instance = PoTokenService._();

  PoTokenService._();

  PoTokenSession? _cachedSession;
  Future<PoTokenSession?>? _inFlightSession;

  WebViewController? _jsController;
  bool _jsModulesLoaded = false;
  Future<void>? _jsInitFuture;

  late final WebViewEjsSolver ejsSolver = WebViewEjsSolver._(this);

  bool get _isSupportedPlatform =>
      !kIsWeb &&
      (Platform.isIOS || Platform.isAndroid) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  /// Pre-warms the PO token session in the background so playback starts fast.
  void warmUp() {
    if (!_isSupportedPlatform) return;
    unawaited(getSession(timeout: const Duration(seconds: 10)));
  }

  /// Returns a valid cached [PoTokenSession], or mints a fresh one via WebView.
  Future<PoTokenSession?> getSession({
    bool forceRefresh = false,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!_isSupportedPlatform) return null;

    if (!forceRefresh && _cachedSession != null && _cachedSession!.isValid) {
      return _cachedSession;
    }

    if (!forceRefresh && _inFlightSession != null) {
      return _inFlightSession;
    }

    final future = _mintSession(timeout: timeout);
    _inFlightSession = future;
    try {
      final session = await future;
      if (session != null) {
        _cachedSession = session;
      }
      return session;
    } finally {
      if (identical(_inFlightSession, future)) {
        _inFlightSession = null;
      }
    }
  }

  Future<PoTokenSession?> _mintSession({required Duration timeout}) async {
    final completer = Completer<PoTokenSession?>();
    Timer? timer;

    try {
      final controller = WebViewController();

      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.addJavaScriptChannel(
        'PoTokenBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          if (completer.isCompleted) return;
          try {
            final decoded = jsonDecode(msg.message);
            if (decoded is Map<String, dynamic>) {
              final pot = (decoded['poToken'] as String? ?? '').trim();
              final vd = (decoded['visitorData'] as String? ?? '').trim();
              if (pot.isNotEmpty) {
                completer.complete(
                  PoTokenSession(
                    poToken: pot,
                    visitorData: vd,
                    fetchedAt: DateTime.now(),
                  ),
                );
              }
            }
          } catch (_) {}
        },
      );

      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) => _injectPotInterceptor(controller),
          onPageFinished: (_) => _injectPotInterceptor(controller),
          onWebResourceError: (_) {},
        ),
      );

      timer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      });

      // Load a lightweight muted embed so YouTube's BotGuard mints a poToken.
      await controller.loadRequest(
        Uri.parse(
          'https://www.youtube.com/embed/dQw4w9WgXcQ?autoplay=1&mute=1&playsinline=1',
        ),
      );

      final result = await completer.future;
      // Unload the embed immediately once captured to free CPU/audio resources.
      unawaited(controller.loadRequest(Uri.parse('about:blank')));
      return result;
    } catch (_) {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
      return null;
    } finally {
      timer?.cancel();
    }
  }

  Future<void> _injectPotInterceptor(WebViewController controller) async {
    const js = r'''
(function() {
  if (window.__potHooked) return;
  window.__potHooked = true;
  function getVisitorData() {
    try {
      if (window.ytcfg && typeof window.ytcfg.get === 'function') {
        return window.ytcfg.get('VISITOR_DATA') || '';
      }
    } catch (_) {}
    return '';
  }
  function checkUrl(u) {
    try {
      if (typeof u === 'string' && u.indexOf('googlevideo.com/videoplayback') !== -1 && u.indexOf('pot=') !== -1) {
        var parsed = new URL(u);
        var pot = parsed.searchParams.get('pot');
        if (pot && window.PoTokenBridge) {
          window.PoTokenBridge.postMessage(JSON.stringify({
            poToken: pot,
            visitorData: getVisitorData()
          }));
        }
      }
    } catch (_) {}
  }
  function checkBody(bodyStr) {
    try {
      if (typeof bodyStr !== 'string') return;
      var b = JSON.parse(bodyStr);
      var pot = b && b.serviceIntegrityDimensions && b.serviceIntegrityDimensions.poToken;
      var vd = b && b.context && b.context.client && b.context.client.visitorData;
      if (pot && window.PoTokenBridge) {
        window.PoTokenBridge.postMessage(JSON.stringify({
          poToken: pot,
          visitorData: vd || getVisitorData()
        }));
      }
    } catch (_) {}
  }
  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function(input, init) {
      try {
        var u = (typeof input === 'string') ? input : (input && input.url);
        checkUrl(u);
        if (typeof u === 'string' && u.indexOf('/youtubei/v1/player') !== -1 && init && init.body) {
          checkBody(init.body);
        }
      } catch (_) {}
      return origFetch.apply(this, arguments);
    };
  }
  var origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(method, url) {
    checkUrl(url);
    this.__ytUrl = url;
    return origOpen.apply(this, arguments);
  };
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function(body) {
    try {
      if (typeof this.__ytUrl === 'string' && this.__ytUrl.indexOf('/youtubei/v1/player') !== -1) {
        checkBody(body);
      }
    } catch (_) {}
    return origSend.apply(this, arguments);
  };
})();
''';
    try {
      await controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<void> _ensureJsReady() async {
    if (_jsModulesLoaded && _jsController != null) return;
    if (_jsInitFuture != null) return _jsInitFuture;

    final init = () async {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      final done = Completer<void>();
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (!done.isCompleted) done.complete();
          },
        ),
      );
      await controller.loadHtmlString(
        '<!DOCTYPE html><html><head></head><body></body></html>',
        baseUrl: 'https://www.youtube.com',
      );
      await done.future.timeout(const Duration(seconds: 4), onTimeout: () {});
      final modules = await EJSBuilder.getJSModules();
      await controller.runJavaScript(modules);
      _jsController = controller;
      _jsModulesLoaded = true;
    }();

    _jsInitFuture = init;
    try {
      await init;
    } catch (e) {
      _jsInitFuture = null;
      rethrow;
    }
  }

  Future<String> _executeEjs(String jsCode) async {
    if (!_isSupportedPlatform) {
      throw UnsupportedError('WebView EJS solver requires iOS or Android');
    }
    await _ensureJsReady();
    final raw = await _jsController!.runJavaScriptReturningResult(jsCode);
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('"') && trimmed.endsWith('"')) {
        final unquoted = jsonDecode(trimmed);
        if (unquoted is String) return unquoted;
      }
      return trimmed;
    }
    return raw.toString();
  }

  void dispose() {
    _jsController = null;
    _jsModulesLoaded = false;
    _jsInitFuture = null;
  }
}

/// `BaseEJSSolver` backed by [PoTokenService]'s headless WebView JS engine.
class WebViewEjsSolver extends BaseEJSSolver {
  final PoTokenService _service;

  WebViewEjsSolver._(this._service);

  @override
  Future<String> executeJavaScript(String jsCode) => _service._executeEjs(jsCode);
}
