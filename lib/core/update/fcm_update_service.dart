import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app_update_screen.dart';
import 'app_update_service.dart';

/// Top-level background FCM handler invoked when the app is backgrounded/terminated.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {}

  // If the message already has a `notification` payload, Android/iOS displays it
  // automatically. For data-only update pushes, surface a local system notification.
  if (message.notification == null &&
      message.data['type'] == 'app_update') {
    final version = (message.data['version'] as String? ?? '').trim();
    final title =
        (message.data['title'] as String? ?? 'Google Music Update Available')
            .trim();
    if (version.isNotEmpty) {
      final enabled = await AppUpdateService.getUpdateNotificationEnabled();
      if (!enabled) return;
      final currentVersion = await AppUpdateService.getAppVersion();
      if (AppUpdateService.compareVersions(version, currentVersion) > 0) {
        await AppUpdateService.showSystemNotification(
          version: version,
          title: title,
        );
      }
    }
  }
}

/// Manages Firebase Cloud Messaging (FCM) topic subscriptions and push handling
/// for instant app update notifications without requiring the app to be open.
class FcmUpdateService {
  static const String topicStableUpdates = 'app_updates_stable';
  static const String topicBetaUpdates = 'app_updates_beta';

  static GlobalKey<NavigatorState>? _navigatorKey;
  static bool _initialized = false;
  static bool _includeBeta = false;

  static bool get _isSupported =>
      !kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST');

  /// Initializes FCM permissions, topic subscriptions, and message listeners.
  static Future<void> initialize(
    GlobalKey<NavigatorState> navigatorKey,
  ) async {
    _navigatorKey = navigatorKey;
    if (!_isSupported || _initialized) return;
    if (Firebase.apps.isEmpty) return;
    _initialized = true;

    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      await syncTopicSubscriptions();

      FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
      FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleNotificationTap(initialMessage);
        });
      }
    } catch (_) {}
  }

  /// Syncs FCM topic subscriptions (`app_updates_stable` / `app_updates_beta`)
  /// with the user's update notification and beta channel preferences.
  static Future<void> syncTopicSubscriptions({
    bool? enabled,
    bool? includeBeta,
  }) async {
    if (includeBeta != null) {
      _includeBeta = includeBeta;
    }
    if (!_isSupported || Firebase.apps.isEmpty) return;

    try {
      final notifEnabled =
          enabled ?? await AppUpdateService.getUpdateNotificationEnabled();
      final messaging = FirebaseMessaging.instance;

      if (notifEnabled) {
        await messaging.subscribeToTopic(topicStableUpdates);
        if (_includeBeta) {
          await messaging.subscribeToTopic(topicBetaUpdates);
        } else {
          await messaging.unsubscribeFromTopic(topicBetaUpdates);
        }
      } else {
        await messaging.unsubscribeFromTopic(topicStableUpdates);
        await messaging.unsubscribeFromTopic(topicBetaUpdates);
      }
    } catch (_) {}
  }

  static Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final type = message.data['type'];
    if (type != 'app_update') return;

    final enabled = await AppUpdateService.getUpdateNotificationEnabled();
    if (!enabled) return;

    final version = (message.data['version'] as String? ?? '').trim();
    final title =
        (message.data['title'] as String? ??
                message.notification?.title ??
                'Google Music Update Available')
            .trim();
    if (version.isEmpty) return;

    final currentVersion = await AppUpdateService.getAppVersion();
    if (AppUpdateService.compareVersions(version, currentVersion) <= 0) return;

    await AppUpdateService.showSystemNotification(
      version: version,
      title: title,
    );
  }

  static void _handleNotificationTap(RemoteMessage message) {
    final type = message.data['type'];
    if (type != null && type != 'app_update') return;

    final nav = _navigatorKey?.currentState;
    if (nav == null) return;
    AppUpdateScreen.show(nav.context);
  }
}
