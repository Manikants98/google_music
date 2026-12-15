import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Persists and manages authenticated YouTube WebView cookies for stream extraction.
class YouTubeCookieService extends ChangeNotifier {
  YouTubeCookieService._();

  /// Singleton instance.
  static final YouTubeCookieService instance = YouTubeCookieService._();

  static const MethodChannel _channel = MethodChannel(
    'com.mkx.google_music/download_notification',
  );

  static const String _storageFileName = 'youtube_cookies.json';

  final Map<String, String> _cookies = <String, String>{};
  bool _initialized = false;

  /// Whether an authenticated YouTube session cookie set is available.
  bool get hasSession =>
      _cookies.isNotEmpty &&
      (_cookies.containsKey('SAPISID') ||
          _cookies.containsKey('__Secure-3PAPISID') ||
          _cookies.containsKey('__Secure-1PAPISID') ||
          (_cookies.containsKey('SID') && _cookies.containsKey('HSID')));

  /// Formatted HTTP Cookie header value, or null if not signed in.
  String? get cookieHeader {
    if (_cookies.isEmpty) return null;
    return _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// Extracts the SAPISID value used to compute YouTube SAPISIDHASH headers.
  String? get sapisid =>
      _cookies['SAPISID'] ??
      _cookies['__Secure-3PAPISID'] ??
      _cookies['__Secure-1PAPISID'];

  /// Loads persisted YouTube cookies from local app storage.
  Future<void> init() async {
    if (_initialized || kIsWeb) return;
    _initialized = true;
    try {
      final file = await _getStorageFile();
      if (file != null && await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _cookies.clear();
          decoded.forEach((key, value) {
            if (value is String && value.isNotEmpty) {
              _cookies[key] = value;
            }
          });
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[YouTubeCookieService] init failed: $e');
    }
  }

  /// Computes the YouTube `Authorization: SAPISIDHASH ...` header value.
  String? buildSapisidHash({String origin = 'https://www.youtube.com'}) {
    final token = sapisid;
    if (token == null || token.isEmpty) return null;
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final digest = sha1.convert(utf8.encode('$timestamp $token $origin'));
    return 'SAPISIDHASH ${timestamp}_$digest';
  }

  /// Captures YouTube cookies from the native WebView CookieManager and persists them.
  Future<bool> captureFromWebView() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final merged = <String, String>{};
      for (final url in const <String>[
        'https://www.youtube.com',
        'https://music.youtube.com',
      ]) {
        final raw = await _channel.invokeMethod<String>(
          'getYoutubeCookies',
          <String, dynamic>{'url': url},
        );
        if (raw != null && raw.isNotEmpty) {
          _parseCookieString(raw, merged);
        }
      }

      if (!merged.containsKey('SAPISID') &&
          !merged.containsKey('__Secure-3PAPISID') &&
          !merged.containsKey('__Secure-1PAPISID')) {
        return false;
      }

      _cookies
        ..clear()
        ..addAll(merged);
      await _persist();
      notifyListeners();
      debugPrint(
        '[YouTubeCookieService] Captured ${_cookies.length} YouTube cookies',
      );
      return true;
    } catch (e) {
      debugPrint('[YouTubeCookieService] captureFromWebView failed: $e');
      return false;
    }
  }

  /// Clears stored YouTube cookies and resets the native WebView cookie jar.
  Future<void> clearSession() async {
    _cookies.clear();
    notifyListeners();
    try {
      final file = await _getStorageFile();
      if (file != null && await file.exists()) {
        await file.delete();
      }
      if (!kIsWeb && Platform.isAndroid) {
        await _channel.invokeMethod<bool>('clearYoutubeCookies');
      }
    } catch (e) {
      debugPrint('[YouTubeCookieService] clearSession failed: $e');
    }
  }

  void _parseCookieString(String raw, Map<String, String> target) {
    for (final part in raw.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final key = part.substring(0, idx).trim();
      final val = part.substring(idx + 1).trim();
      if (key.isNotEmpty && val.isNotEmpty) {
        target[key] = val;
      }
    }
  }

  Future<File?> _getStorageFile() async {
    if (kIsWeb) return null;
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}$_storageFileName');
  }

  Future<void> _persist() async {
    final file = await _getStorageFile();
    if (file == null) return;
    await file.writeAsString(jsonEncode(_cookies), flush: true);
  }
}
