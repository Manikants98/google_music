import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../models/playlist_model.dart';
import '../../models/song_model.dart';
import '../audio/music_player_controller.dart';
import '../auth/google_auth_service.dart';
import '../update/app_update_service.dart';

/// Manages bidirectional Cloud Firestore backup and restore for liked songs,
/// custom playlists, listening history, and playback statistics.
class CloudSyncService extends ChangeNotifier {
  CloudSyncService._internal();

  /// Shared singleton instance.
  static final CloudSyncService instance = CloudSyncService._internal();

  FirebaseFirestore? get _firestore =>
      Firebase.apps.isNotEmpty ? FirebaseFirestore.instance : null;

  bool _isSyncing = false;
  bool _likedDirty = false;
  bool _historyDirty = false;
  DateTime? _lastSyncedAt;
  String? _lastError;
  String? _initialSyncedUid;
  int _lastCloudLikedMs = 0;
  int _lastCloudHistoryMs = 0;
  Timer? _debounceTimer;
  String? _realtimeUid;
  final List<StreamSubscription<dynamic>> _realtimeSubs =
      <StreamSubscription<dynamic>>[];
  MusicPlayerController? _attachedController;
  VoidCallback? _controllerListener;
  VoidCallback? _playlistListener;

  /// Whether a cloud sync operation is currently in progress.
  bool get isSyncing => _isSyncing;

  /// Timestamp of the most recent successful cloud sync.
  DateTime? get lastSyncedAt => _lastSyncedAt;

  /// Last error message recorded during sync, if any.
  String? get lastError => _lastError;

  /// Attaches listeners to [controller] and its playlist service so local
  /// library updates schedule debounced background backups when signed in.
  void attachController(MusicPlayerController controller) {
    if (identical(_attachedController, controller)) return;

    detachController();
    _attachedController = controller;
    _controllerListener = () => scheduleBackup(controller);
    _playlistListener = () => scheduleBackup(controller);
    controller.addListener(_controllerListener!);
    controller.playlistService.addListener(_playlistListener!);
    controller.onLikedSongsChanged = () {
      _likedDirty = true;
    };
    controller.onHistoryCleared = () {
      _historyDirty = true;
    };
    controller.playlistService.onPlaylistDeleted = (String playlistId) {
      unawaited(deleteCloudPlaylist(playlistId));
    };
  }

  /// Detaches any active controller listeners and cancels pending backups.
  void detachController() {
    _stopRealtimeSync();
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final MusicPlayerController? prev = _attachedController;
    if (prev != null) {
      if (_controllerListener != null) {
        prev.removeListener(_controllerListener!);
      }
      if (_playlistListener != null) {
        prev.playlistService.removeListener(_playlistListener!);
      }
      prev.onLikedSongsChanged = null;
      prev.onHistoryCleared = null;
      prev.playlistService.onPlaylistDeleted = null;
    }
    _attachedController = null;
    _controllerListener = null;
    _playlistListener = null;
  }

  /// Cancels any pending debounced background sync timer.
  void cancelPendingBackup() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  /// Schedules a debounced background backup after 3 seconds of inactivity.
  void scheduleBackup(MusicPlayerController controller) {
    if (_firestore == null) return;
    final String? authUid = GoogleAuthService.instance.firebaseUid;
    final String? profileUid =
        GoogleAuthService.instance.currentUser?.firebaseUid;
    if (_isSyncing ||
        authUid == null ||
        profileUid == null ||
        profileUid != authUid) {
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 3), () {
      unawaited(syncNow(controller));
    });
  }

  /// Switches local per-account storage to [accountKey] (0ms local load)
  /// without erasing other accounts' caches, and syncs if Firebase Auth matches.
  Future<void> handleAccountSwitch(
    MusicPlayerController controller,
    String accountKey,
  ) async {
    cancelPendingBackup();
    _stopRealtimeSync();
    _initialSyncedUid = null;
    _likedDirty = false;
    _historyDirty = false;
    _lastCloudLikedMs = 0;
    _lastCloudHistoryMs = 0;
    await controller.switchAccountStorage(accountKey);
    await _writeOwnerUid(accountKey);
    await syncNow(controller, preferCloud: true);
  }

  /// Deletes a playlist document from Cloud Firestore when removed locally.
  Future<void> deleteCloudPlaylist(String playlistId) async {
    final FirebaseFirestore? firestore = _firestore;
    if (firestore == null) return;
    final String? uid = GoogleAuthService.instance.firebaseUid;
    final String? profileUid =
        GoogleAuthService.instance.currentUser?.firebaseUid;
    if (uid == null || (profileUid != null && profileUid != uid)) {
      return;
    }
    try {
      await firestore
          .collection('users')
          .doc(uid)
          .collection('playlists')
          .doc(playlistId)
          .delete();
    } catch (e) {
      debugPrint('[CloudSyncService] Failed to delete cloud playlist: $e');
    }
  }

  /// Performs a full merge-and-backup sync with Cloud Firestore for the
  /// currently signed-in Firebase user. When [preferCloud] is true (e.g.
  /// pull-to-refresh), newer remote updates including unlikes and clears
  /// replace stale local lists unless there are pending local edits.
  Future<bool> syncNow(
    MusicPlayerController controller, {
    bool preferCloud = false,
  }) async {
    final FirebaseFirestore? firestore = _firestore;
    if (firestore == null) return false;
    final String? uid = GoogleAuthService.instance.firebaseUid;
    final String? profileUid =
        GoogleAuthService.instance.currentUser?.firebaseUid;
    if (uid == null ||
        _isSyncing ||
        profileUid == null ||
        profileUid != uid) {
      return false;
    }

    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      final String? previousOwnerUid = await _readOwnerUid();
      if (previousOwnerUid != null &&
          previousOwnerUid.isNotEmpty &&
          previousOwnerUid != uid) {
        await controller.switchAccountStorage(uid);
      }
      await _writeOwnerUid(uid);

      final DocumentReference<Map<String, dynamic>> userDoc = firestore
          .collection('users')
          .doc(uid);
      final CollectionReference<Map<String, dynamic>> libraryCol = userDoc
          .collection('library');

      final bool isInitialSync = _initialSyncedUid != uid;
      await _syncUserAndDeviceInfo(userDoc, uid);
      await _syncLikedSongs(
        libraryCol.doc('liked_songs'),
        controller,
        mergeFromCloud: isInitialSync || preferCloud,
        preferCloud: preferCloud,
      );
      await _syncPlaylists(userDoc.collection('playlists'), controller);
      await _syncHistory(
        libraryCol.doc('history'),
        controller,
        mergeFromCloud: isInitialSync || preferCloud,
        preferCloud: preferCloud,
      );
      await _syncStats(libraryCol.doc('stats'), controller);
      await _syncSettings(
        libraryCol.doc('settings'),
        controller,
        mergeFromCloud: isInitialSync || preferCloud,
      );

      _initialSyncedUid = uid;
      _lastSyncedAt = DateTime.now();
      _startRealtimeSync(uid, controller);
      return true;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('[CloudSyncService] Sync failed: $e');
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _syncLikedSongs(
    DocumentReference<Map<String, dynamic>> docRef,
    MusicPlayerController controller, {
    bool mergeFromCloud = true,
    bool preferCloud = false,
  }) async {
    bool shouldWriteToCloud = _likedDirty;
    if (mergeFromCloud) {
      final DocumentSnapshot<Map<String, dynamic>> snap = await docRef.get();
      final Map<String, dynamic>? data = snap.data();
      if (!snap.exists) {
        shouldWriteToCloud = true;
      } else if (data != null && data['songs'] is List) {
        final List<SongModel> cloudSongs = _parseSongList(
          data['songs'] as List<dynamic>,
        );
        final int cloudMs = (data['clientUpdatedAtMs'] as num?)?.toInt() ?? 0;
        final bool cloudIsNewer = cloudMs > _lastCloudLikedMs;
        if (!_likedDirty && (preferCloud || cloudIsNewer)) {
          await controller.replaceLikedSongsFromCloud(cloudSongs);
          _lastCloudLikedMs = cloudMs;
          return;
        }
        if (cloudSongs.isNotEmpty) {
          await controller.mergeCloudLikedSongs(cloudSongs);
          shouldWriteToCloud = true;
        }
        if (cloudMs > _lastCloudLikedMs) {
          _lastCloudLikedMs = cloudMs;
        }
      }
    } else {
      shouldWriteToCloud = true;
    }

    if (!shouldWriteToCloud) return;

    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    await docRef.set(<String, dynamic>{
      'songs': controller.likedSongs.map((SongModel s) => s.toMap()).toList(),
      'clientUpdatedAtMs': nowMs,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    _lastCloudLikedMs = nowMs;
    _likedDirty = false;
  }

  Future<void> _syncPlaylists(
    CollectionReference<Map<String, dynamic>> colRef,
    MusicPlayerController controller,
  ) async {
    final QuerySnapshot<Map<String, dynamic>> snapshot = await colRef.get();
    for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
        in snapshot.docs) {
      final Map<String, dynamic> map = <String, dynamic>{
        ...doc.data(),
        'id': doc.id,
      };
      final PlaylistModel cloudPlaylist = PlaylistModel.fromMap(map);
      await controller.playlistService.upsertCloudPlaylist(cloudPlaylist);
    }

    for (final PlaylistModel local in controller.playlistService.playlists) {
      await colRef.doc(local.id).set(<String, dynamic>{
        ...local.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }
  }

  Future<void> _syncHistory(
    DocumentReference<Map<String, dynamic>> docRef,
    MusicPlayerController controller, {
    bool mergeFromCloud = true,
    bool preferCloud = false,
  }) async {
    bool shouldWriteToCloud = _historyDirty;
    if (mergeFromCloud) {
      final DocumentSnapshot<Map<String, dynamic>> snap = await docRef.get();
      final Map<String, dynamic>? data = snap.data();
      if (!snap.exists) {
        shouldWriteToCloud = true;
      } else if (data != null && data['songs'] is List) {
        final List<SongModel> cloudSongs = _parseSongList(
          data['songs'] as List<dynamic>,
        );
        final int cloudMs = (data['clientUpdatedAtMs'] as num?)?.toInt() ?? 0;
        final bool cloudIsNewer = cloudMs > _lastCloudHistoryMs;
        if (!_historyDirty && (preferCloud || cloudIsNewer)) {
          await controller.replaceHistoryFromCloud(cloudSongs);
          _lastCloudHistoryMs = cloudMs;
          return;
        }
        if (cloudSongs.isNotEmpty) {
          await controller.mergeCloudHistory(cloudSongs);
          shouldWriteToCloud = true;
        }
        if (cloudMs > _lastCloudHistoryMs) {
          _lastCloudHistoryMs = cloudMs;
        }
      }
    } else {
      shouldWriteToCloud = true;
    }

    if (!shouldWriteToCloud) return;

    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    await docRef.set(<String, dynamic>{
      'songs': controller.history
          .take(100)
          .map((SongModel s) => s.toMap())
          .toList(),
      'clientUpdatedAtMs': nowMs,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    _lastCloudHistoryMs = nowMs;
    _historyDirty = false;
  }

  Future<void> _syncStats(
    DocumentReference<Map<String, dynamic>> docRef,
    MusicPlayerController controller,
  ) async {
    final DocumentSnapshot<Map<String, dynamic>> snap = await docRef.get();
    final Map<String, dynamic>? data = snap.data();
    if (data != null) {
      final int cloudSeconds =
          (data['totalListenSeconds'] as num?)?.toInt() ?? 0;
      if (cloudSeconds > controller.behaviorTracker.totalListenSeconds) {
        controller.behaviorTracker.loadFromMap(
          data.map((String k, dynamic v) => MapEntry<String, Object?>(k, v)),
        );
      }
    }

    await docRef.set(<String, dynamic>{
      ...controller.behaviorTracker.toMap(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> _syncSettings(
    DocumentReference<Map<String, dynamic>> docRef,
    MusicPlayerController controller, {
    bool mergeFromCloud = true,
  }) async {
    if (mergeFromCloud) {
      final DocumentSnapshot<Map<String, dynamic>> snap = await docRef.get();
      final Map<String, dynamic>? data = snap.data();
      if (data != null && data.isNotEmpty) {
        await controller.applyCloudSettings(data);
      }
    }

    await docRef.set(<String, dynamic>{
      ...controller.exportSettingsMap(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  static const String _adminWebhookUrl = String.fromEnvironment(
    'ADMIN_WEBHOOK_URL',
    defaultValue: 'https://googlemusic.vercel.app/api/notify_admin',
  );
  static const String _adminWebhookSecret = String.fromEnvironment(
    'ADMIN_WEBHOOK_SECRET',
  );

  Future<void> _syncUserAndDeviceInfo(
    DocumentReference<Map<String, dynamic>> userDoc,
    String uid,
  ) async {
    final GoogleUserProfile? profile = GoogleAuthService.instance.currentUser;
    final ({String deviceKey, Map<String, dynamic> data}) device =
        await _collectDeviceInfo();
    final DocumentSnapshot<Map<String, dynamic>> existingSnap = await userDoc
        .get();
    final bool isNewUser =
        !existingSnap.exists ||
        existingSnap.data()?['firstRegisteredAt'] == null;

    final String resolvedDeviceName =
        (device.data['deviceName'] ??
                device.data['model'] ??
                device.data['computerName'] ??
                'Android Device')
            .toString();

    await userDoc.set(<String, dynamic>{
      'uid': uid,
      'email': profile?.email ?? '',
      'displayName': profile?.displayName ?? '',
      'photoUrl': profile?.photoUrl ?? '',
      'appVersion': AppUpdateService.currentAppVersion,
      'platform': device.data['platform'],
      'locale': device.data['locale'],
      'timeZone': device.data['timeZone'],
      'deviceBrand': device.data['brand'] ?? device.data['manufacturer'] ?? '',
      'deviceModel': device.data['model'] ?? device.data['computerName'] ?? '',
      'deviceName': device.data['deviceName'] ?? '',
      'osVersion':
          device.data['osVersion'] ??
          (kIsWeb ? 'Web' : Platform.operatingSystemVersion),
      if (isNewUser) 'firstRegisteredAt': FieldValue.serverTimestamp(),
      'lastActiveAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await userDoc
        .collection('devices')
        .doc(device.deviceKey)
        .set(<String, dynamic>{
          ...device.data,
          'lastSeenAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

    if (isNewUser) {
      unawaited(
        _dispatchAdminRegistrationAlert(
          uid: uid,
          displayName: profile?.displayName ?? '',
          email: profile?.email ?? '',
          deviceName: resolvedDeviceName,
        ),
      );
    }
  }

  Future<void> _dispatchAdminRegistrationAlert({
    required String uid,
    required String displayName,
    required String email,
    required String deviceName,
  }) async {
    final String cleanName = displayName.trim().isNotEmpty
        ? displayName.trim()
        : (email.isNotEmpty ? email : 'New User');
    const String title = 'New User Registered • Google Music';
    final String body =
        '$cleanName (${email.isNotEmpty ? email : uid}) joined from $deviceName • v${AppUpdateService.currentAppVersion}';

    try {
      final FirebaseFirestore? firestore = _firestore;
      if (firestore == null) return;
      await firestore.collection('admin_alerts').doc(uid).set(<String, dynamic>{
        'type': 'new_user_registration',
        'uid': uid,
        'displayName': cleanName,
        'email': email,
        'deviceName': deviceName,
        'appVersion': AppUpdateService.currentAppVersion,
        'title': title,
        'body': body,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[CloudSyncService] Admin alert write error: $e');
    }

    if (_adminWebhookUrl.isEmpty) return;
    try {
      await http
          .post(
            Uri.parse(_adminWebhookUrl),
            headers: <String, String>{
              'Content-Type': 'application/json',
              if (_adminWebhookSecret.isNotEmpty)
                'x-webhook-secret': _adminWebhookSecret,
            },
            body: jsonEncode(<String, dynamic>{
              'uid': uid,
              'displayName': cleanName,
              'email': email,
              'deviceName': deviceName,
              'appVersion': AppUpdateService.currentAppVersion,
            }),
          )
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('[CloudSyncService] Admin webhook error: $e');
    }
  }

  Future<({String deviceKey, Map<String, dynamic> data})>
  _collectDeviceInfo() async {
    final DeviceInfoPlugin plugin = DeviceInfoPlugin();
    if (kIsWeb) {
      String browserLabel = 'Web Browser';
      String platformName = 'web';
      try {
        final WebBrowserInfo webInfo = await plugin.webBrowserInfo;
        browserLabel = webInfo.browserName.name;
        platformName = webInfo.platform ?? 'web';
      } catch (e) {
        debugPrint('[CloudSyncService] Web device info error: $e');
      }
      final Map<String, dynamic> webData = <String, dynamic>{
        'platform': 'web',
        'deviceName': browserLabel,
        'brand': 'Web',
        'model': browserLabel,
        'osVersion': platformName,
        'timeZone': DateTime.now().timeZoneName,
        'appVersion': AppUpdateService.currentAppVersion,
      };
      final String sanitizedWebKey = 'web_$browserLabel'
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_');
      return (deviceKey: sanitizedWebKey, data: webData);
    }

    final Map<String, dynamic> data = <String, dynamic>{
      'platform': Platform.operatingSystem,
      'locale': Platform.localeName,
      'timeZone': DateTime.now().timeZoneName,
      'appVersion': AppUpdateService.currentAppVersion,
    };
    String rawKey = '${Platform.operatingSystem}_${Platform.localHostname}';

    try {
      if (Platform.isAndroid) {
        final AndroidDeviceInfo info = await plugin.androidInfo;
        data['deviceName'] = info.name;
        data['brand'] = info.brand;
        data['manufacturer'] = info.manufacturer;
        data['model'] = info.model;
        data['device'] = info.device;
        data['product'] = info.product;
        data['hardware'] = info.hardware;
        data['osVersion'] =
            'Android ${info.version.release} (SDK ${info.version.sdkInt})';
        data['sdkInt'] = info.version.sdkInt;
        data['isPhysicalDevice'] = info.isPhysicalDevice;
        data['supportedAbis'] = info.supportedAbis;
        rawKey = '${info.brand}_${info.model}_${info.id}';
      } else if (Platform.isIOS) {
        final IosDeviceInfo info = await plugin.iosInfo;
        data['brand'] = 'Apple';
        data['model'] = info.utsname.machine;
        data['deviceName'] = info.name;
        data['osVersion'] = '${info.systemName} ${info.systemVersion}';
        data['isPhysicalDevice'] = info.isPhysicalDevice;
        rawKey = 'ios_${info.utsname.machine}_${info.identifierForVendor ?? ''}';
      } else if (Platform.isMacOS) {
        final MacOsDeviceInfo info = await plugin.macOsInfo;
        data['brand'] = 'Apple';
        data['model'] = info.model;
        data['computerName'] = info.computerName;
        data['arch'] = info.arch;
        data['osVersion'] = info.osRelease;
        rawKey = 'macos_${info.model}_${info.computerName}';
      } else if (Platform.isWindows) {
        final WindowsDeviceInfo info = await plugin.windowsInfo;
        data['computerName'] = info.computerName;
        data['model'] = info.productName;
        data['osVersion'] = '${info.productName} (${info.displayVersion})';
        data['cores'] = info.numberOfCores;
        data['memoryMb'] = info.systemMemoryInMegabytes;
        rawKey = 'windows_${info.computerName}';
      }
    } catch (e) {
      debugPrint('[CloudSyncService] Device info collection error: $e');
    }

    final String sanitizedKey = rawKey
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return (
      deviceKey: sanitizedKey.isEmpty ? 'unknown_device' : sanitizedKey,
      data: data,
    );
  }

  List<SongModel> _parseSongList(List<dynamic> rawList) {
    final List<SongModel> parsed = <SongModel>[];
    for (final dynamic item in rawList) {
      if (item is Map) {
        parsed.add(SongModel.fromMap(Map<String, dynamic>.from(item)));
      }
    }
    return parsed;
  }

  Future<File> _resolveMetaFile() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/cloud_sync_meta.json');
  }

  Future<String?> _readOwnerUid() async {
    if (kIsWeb) return null;
    try {
      final File file = await _resolveMetaFile();
      if (!await file.exists()) return null;
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return decoded['ownerUid']?.toString();
      }
    } catch (_) {}
    return null;
  }

  Future<void> _writeOwnerUid(String uid) async {
    if (kIsWeb) return;
    try {
      final File file = await _resolveMetaFile();
      await file.writeAsString(
        jsonEncode(<String, dynamic>{'ownerUid': uid}),
        flush: true,
      );
    } catch (e) {
      debugPrint('[CloudSyncService] Failed to persist ownerUid: $e');
    }
  }

  void _startRealtimeSync(String uid, MusicPlayerController controller) {
    final FirebaseFirestore? firestore = _firestore;
    if (firestore == null) return;
    if (_realtimeUid == uid && _realtimeSubs.isNotEmpty) return;
    _stopRealtimeSync();
    _realtimeUid = uid;

    final DocumentReference<Map<String, dynamic>> userDoc = firestore
        .collection('users')
        .doc(uid);
    final CollectionReference<Map<String, dynamic>> libraryCol = userDoc
        .collection('library');

    _realtimeSubs.add(
      libraryCol.doc('liked_songs').snapshots().listen((
        DocumentSnapshot<Map<String, dynamic>> snap,
      ) {
        if (_isSyncing ||
            _likedDirty ||
            snap.metadata.hasPendingWrites ||
            GoogleAuthService.instance.firebaseUid != uid) {
          return;
        }
        final Map<String, dynamic>? data = snap.data();
        if (data == null || data['songs'] is! List) return;
        final int cloudMs = (data['clientUpdatedAtMs'] as num?)?.toInt() ?? 0;
        if (cloudMs <= _lastCloudLikedMs) return;
        _lastCloudLikedMs = cloudMs;
        final List<SongModel> cloudSongs = _parseSongList(
          data['songs'] as List<dynamic>,
        );
        unawaited(controller.replaceLikedSongsFromCloud(cloudSongs));
      }),
    );

    _realtimeSubs.add(
      libraryCol.doc('history').snapshots().listen((
        DocumentSnapshot<Map<String, dynamic>> snap,
      ) {
        if (_isSyncing ||
            _historyDirty ||
            snap.metadata.hasPendingWrites ||
            GoogleAuthService.instance.firebaseUid != uid) {
          return;
        }
        final Map<String, dynamic>? data = snap.data();
        if (data == null || data['songs'] is! List) return;
        final int cloudMs = (data['clientUpdatedAtMs'] as num?)?.toInt() ?? 0;
        if (cloudMs <= _lastCloudHistoryMs) return;
        _lastCloudHistoryMs = cloudMs;
        final List<SongModel> cloudSongs = _parseSongList(
          data['songs'] as List<dynamic>,
        );
        unawaited(controller.replaceHistoryFromCloud(cloudSongs));
      }),
    );

    _realtimeSubs.add(
      userDoc.collection('playlists').snapshots().listen((
        QuerySnapshot<Map<String, dynamic>> snapshot,
      ) {
        if (_isSyncing ||
            snapshot.metadata.hasPendingWrites ||
            GoogleAuthService.instance.firebaseUid != uid) {
          return;
        }
        for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
            in snapshot.docs) {
          final PlaylistModel cloudPlaylist = PlaylistModel.fromMap(
            <String, dynamic>{...doc.data(), 'id': doc.id},
          );
          unawaited(
            controller.playlistService.upsertCloudPlaylist(cloudPlaylist),
          );
        }
      }),
    );

    _realtimeSubs.add(
      libraryCol.doc('settings').snapshots().listen((
        DocumentSnapshot<Map<String, dynamic>> snap,
      ) {
        if (_isSyncing ||
            snap.metadata.hasPendingWrites ||
            GoogleAuthService.instance.firebaseUid != uid) {
          return;
        }
        final Map<String, dynamic>? data = snap.data();
        if (data != null && data.isNotEmpty) {
          unawaited(controller.applyCloudSettings(data));
        }
      }),
    );
  }

  void _stopRealtimeSync() {
    for (final StreamSubscription<dynamic> sub in _realtimeSubs) {
      unawaited(sub.cancel());
    }
    _realtimeSubs.clear();
    _realtimeUid = null;
  }
}
