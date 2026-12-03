import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../models/playlist_model.dart';
import '../../models/song_model.dart';
import '../audio/music_player_controller.dart';
import '../auth/google_auth_service.dart';

/// Manages bidirectional Cloud Firestore backup and restore for liked songs,
/// custom playlists, listening history, and playback statistics.
class CloudSyncService extends ChangeNotifier {
  CloudSyncService._internal();

  /// Shared singleton instance.
  static final CloudSyncService instance = CloudSyncService._internal();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  bool _isSyncing = false;
  DateTime? _lastSyncedAt;
  String? _lastError;
  Timer? _debounceTimer;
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
  }

  /// Detaches any active controller listeners and cancels pending backups.
  void detachController() {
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
    }
    _attachedController = null;
    _controllerListener = null;
    _playlistListener = null;
  }

  /// Schedules a debounced background backup after 3 seconds of inactivity.
  void scheduleBackup(MusicPlayerController controller) {
    if (_isSyncing || GoogleAuthService.instance.firebaseUid == null) {
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 3), () {
      unawaited(syncNow(controller));
    });
  }

  /// Performs a full merge-and-backup sync with Cloud Firestore for the
  /// currently signed-in Firebase user. Returns `true` if sync succeeded.
  Future<bool> syncNow(MusicPlayerController controller) async {
    final String? uid = GoogleAuthService.instance.firebaseUid;
    if (uid == null || _isSyncing) {
      return false;
    }

    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      final DocumentReference<Map<String, dynamic>> userDoc = _firestore
          .collection('users')
          .doc(uid);
      final CollectionReference<Map<String, dynamic>> libraryCol = userDoc
          .collection('library');

      await _syncLikedSongs(libraryCol.doc('liked_songs'), controller);
      await _syncPlaylists(userDoc.collection('playlists'), controller);
      await _syncHistory(libraryCol.doc('history'), controller);
      await _syncStats(libraryCol.doc('stats'), controller);

      _lastSyncedAt = DateTime.now();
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
    MusicPlayerController controller,
  ) async {
    final DocumentSnapshot<Map<String, dynamic>> snap = await docRef.get();
    final Map<String, dynamic>? data = snap.data();
    if (data != null && data['songs'] is List) {
      final List<SongModel> cloudSongs = _parseSongList(
        data['songs'] as List<dynamic>,
      );
      if (cloudSongs.isNotEmpty) {
        await controller.mergeCloudLikedSongs(cloudSongs);
      }
    }

    await docRef.set(<String, dynamic>{
      'songs': controller.likedSongs.map((SongModel s) => s.toMap()).toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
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
    MusicPlayerController controller,
  ) async {
    final DocumentSnapshot<Map<String, dynamic>> snap = await docRef.get();
    final Map<String, dynamic>? data = snap.data();
    if (data != null && data['songs'] is List) {
      final List<SongModel> cloudSongs = _parseSongList(
        data['songs'] as List<dynamic>,
      );
      if (cloudSongs.isNotEmpty) {
        await controller.mergeCloudHistory(cloudSongs);
      }
    }

    await docRef.set(<String, dynamic>{
      'songs': controller.history
          .take(100)
          .map((SongModel s) => s.toMap())
          .toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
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

  List<SongModel> _parseSongList(List<dynamic> rawList) {
    final List<SongModel> parsed = <SongModel>[];
    for (final dynamic item in rawList) {
      if (item is Map) {
        parsed.add(SongModel.fromMap(Map<String, dynamic>.from(item)));
      }
    }
    return parsed;
  }
}
