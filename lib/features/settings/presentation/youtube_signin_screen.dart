import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/auth/youtube_cookie_service.dart';

/// In-app WebView screen allowing the user to sign in to YouTube so
/// authenticated session cookies can be used for bot-check-free playback.
class YouTubeSignInScreen extends StatefulWidget {
  /// Optional Google account email to pre-fill on the sign-in form.
  final String? emailHint;

  /// Creates a [YouTubeSignInScreen].
  const YouTubeSignInScreen({super.key, this.emailHint});

  /// Ensures a YouTube playback session is connected, opening [YouTubeSignInScreen] if needed.
  static Future<bool> ensureConnected(
    BuildContext context, {
    String? emailHint,
  }) async {
    if (kIsWeb || YouTubeCookieService.instance.hasSession) return true;
    if (!context.mounted) return false;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => YouTubeSignInScreen(emailHint: emailHint),
      ),
    );
    return result == true || YouTubeCookieService.instance.hasSession;
  }

  @override
  State<YouTubeSignInScreen> createState() => _YouTubeSignInScreenState();
}

class _YouTubeSignInScreenState extends State<YouTubeSignInScreen> {
  String get _loginUrl {
    final base =
        'https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2F%3Fapp%3Ddesktop&hl=en';
    final hint = widget.emailHint?.trim();
    if (hint != null && hint.isNotEmpty) {
      return '$base&Email=${Uri.encodeQueryComponent(hint)}';
    }
    return base;
  }

  static const String _chromeUserAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  double _progress = 0;
  bool _capturing = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_chromeUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (int progress) {
            if (!mounted) return;
            setState(() => _progress = progress / 100.0);
          },
          onPageFinished: (String url) {
            _tryCaptureCookies(url);
          },
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl));
  }

  Future<void> _tryCaptureCookies(String url, {bool manual = false}) async {
    if (_completed || _capturing) return;
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    final isYouTubeHost =
        host.endsWith('youtube.com') || host.endsWith('youtu.be');
    if (!manual && !isYouTubeHost) return;

    _capturing = true;
    try {
      final captured = await YouTubeCookieService.instance.captureFromWebView();
      if (!mounted) return;
      if (captured) {
        _completed = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('YouTube playback session connected.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        Navigator.of(context).pop(true);
      } else if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please finish signing in to YouTube first.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _capturing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('YouTube Playback Sign-In'),
        actions: [
          TextButton(
            onPressed: () async {
              final url = await _controller.currentUrl() ?? '';
              await _tryCaptureCookies(url, manual: true);
            },
            child: const Text('Done'),
          ),
        ],
        bottom: _progress < 1.0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                  minHeight: 3,
                  color: theme.colorScheme.primary,
                ),
              )
            : null,
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
