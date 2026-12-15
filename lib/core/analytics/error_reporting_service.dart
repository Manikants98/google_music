import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../auth/google_auth_service.dart';
import '../update/app_update_service.dart';

/// Captures app, UI, and playback errors and reports them to Firestore for admin diagnostics.
class ErrorReportingService {
  ErrorReportingService._();

  /// Shared singleton instance.
  static final ErrorReportingService instance = ErrorReportingService._();

  final Map<String, DateTime> _recentSignatures = <String, DateTime>{};
  Map<String, dynamic>? _cachedDeviceMeta;
  bool _handlersInstalled = false;

  /// Installs global Flutter and platform error hooks once.
  void installGlobalHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;

    final FlutterExceptionHandler? previousFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      previousFlutterError?.call(details);
      unawaited(
        reportError(
          category: 'ui',
          message: details.exceptionAsString(),
          stackTrace: details.stack,
          context: details.context?.toDescription(),
        ),
      );
    };

    final bool Function(Object, StackTrace)? previousPlatformError =
        PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(
        reportError(
          category: 'runtime',
          message: error.toString(),
          stackTrace: stack,
        ),
      );
      return previousPlatformError?.call(error, stack) ?? false;
    };
  }

  /// Reports a playback or stream extraction failure with track context.
  Future<void> reportPlaybackError({
    required String message,
    String? songId,
    String? songTitle,
    String? artist,
    StackTrace? stackTrace,
  }) {
    return reportError(
      category: 'playback',
      message: message,
      stackTrace: stackTrace,
      extra: <String, dynamic>{
        if (songId != null && songId.isNotEmpty) 'songId': songId,
        if (songTitle != null && songTitle.isNotEmpty) 'songTitle': songTitle,
        if (artist != null && artist.isNotEmpty) 'artist': artist,
      },
    );
  }

  /// Reports an error event to Firestore with user and device metadata.
  Future<void> reportError({
    required String category,
    required String message,
    StackTrace? stackTrace,
    String? context,
    Map<String, dynamic>? extra,
  }) async {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;

    final signature = '$category::$trimmed';
    final now = DateTime.now();
    final lastSent = _recentSignatures[signature];
    if (lastSent != null && now.difference(lastSent).inSeconds < 60) {
      return;
    }
    _recentSignatures[signature] = now;
    if (_recentSignatures.length > 50) {
      _recentSignatures.clear();
    }

    try {
      final deviceMeta = await _getDeviceMeta();
      final authUser = GoogleAuthService.instance.currentUser;
      final firebaseUser = FirebaseAuth.instance.currentUser;
      final uid = firebaseUser?.uid ?? authUser?.id ?? 'guest';

      final stackStr = stackTrace?.toString() ?? '';
      final truncatedStack = stackStr.length > 1500
          ? stackStr.substring(0, 1500)
          : stackStr;

      final payload = <String, dynamic>{
        'category': category,
        'message': trimmed.length > 500 ? trimmed.substring(0, 500) : trimmed,
        if (truncatedStack.isNotEmpty) 'stackTrace': truncatedStack,
        if (context != null && context.isNotEmpty) 'context': context,
        'uid': uid,
        'userEmail': authUser?.email ?? firebaseUser?.email ?? '',
        'userName': authUser?.displayName ?? firebaseUser?.displayName ?? 'Guest',
        ...deviceMeta,
        ...?extra,
        'resolved': false,
        'createdAt': FieldValue.serverTimestamp(),
      };

      final firestore = FirebaseFirestore.instance;
      await firestore.collection('error_logs').add(payload);

      if (firebaseUser != null) {
        await firestore
            .collection('users')
            .doc(firebaseUser.uid)
            .collection('errors')
            .add(payload);
      }
    } catch (e) {
      debugPrint('[ErrorReportingService] Failed to log error: $e');
    }
  }

  Future<Map<String, dynamic>> _getDeviceMeta() async {
    if (_cachedDeviceMeta != null) return _cachedDeviceMeta!;

    final meta = <String, dynamic>{
      'platform': kIsWeb ? 'web' : Platform.operatingSystem,
      'appVersion': AppUpdateService.currentAppVersion,
      'deviceName': kIsWeb ? 'Web Browser' : Platform.localHostname,
      'deviceId': kIsWeb ? 'web_browser' : Platform.localHostname,
    };

    if (!kIsWeb) {
      try {
        final plugin = DeviceInfoPlugin();
        if (Platform.isAndroid) {
          final info = await plugin.androidInfo;
          final brand = info.brand.trim();
          final model = info.model.trim();
          meta['brand'] = brand;
          meta['model'] = model;
          meta['deviceName'] = info.name.trim().isNotEmpty
              ? info.name.trim()
              : '$brand $model'.trim();
          meta['osVersion'] =
              'Android ${info.version.release} (SDK ${info.version.sdkInt})';
          meta['deviceId'] = '${brand}_${model}_${info.id}'
              .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
        } else if (Platform.isIOS) {
          final info = await plugin.iosInfo;
          meta['brand'] = 'Apple';
          meta['model'] = info.utsname.machine;
          meta['deviceName'] = info.name;
          meta['osVersion'] = '${info.systemName} ${info.systemVersion}';
          meta['deviceId'] = (info.identifierForVendor ?? info.utsname.machine)
              .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
        }
      } catch (_) {}
    }

    _cachedDeviceMeta = meta;
    return meta;
  }
}
