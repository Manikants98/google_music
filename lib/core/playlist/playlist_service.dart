import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/playlist_model.dart';
import '../../models/song_model.dart';

/// Persistent service managing creation, updates, and persistence of custom playlists.
class PlaylistService extends ChangeNotifier {
  /// In-memory cache of custom playlists.
  final List<PlaylistModel> _playlists = <PlaylistModel>[];

  /// File handle where playlists JSON is persisted on disk.
  File? _storageFile;

  /// Active account folder key (`'guest'` or user UID).
  String _activeAccountKey = 'guest';

  /// Optional callback invoked when a playlist is explicitly deleted.
  void Function(String playlistId)? onPlaylistDeleted;

  /// Gets immutable list of all custom user playlists.
  List<PlaylistModel> get playlists =>
      List<PlaylistModel>.unmodifiable(_playlists);

  /// Initializes playlist service by loading persisted playlists for [accountKey].
  Future<void> initialize({String accountKey = 'guest'}) async {
    try {
      _activeAccountKey = accountKey;
      final docDir = await getApplicationDocumentsDirectory();
      final accountDir = Directory('${docDir.path}/accounts/$_activeAccountKey');
      await accountDir.create(recursive: true);
      final targetFile = File('${accountDir.path}/user_playlists.json');
      final legacyFile = File('${docDir.path}/user_playlists.json');
      if (!await targetFile.exists() && await legacyFile.exists()) {
        await legacyFile.rename(targetFile.path);
      }
      _storageFile = targetFile;
      await _loadPersistedPlaylists();
    } catch (e) {
      debugPrint('[PlaylistService] Initialization error: $e');
    }
  }

  /// Switches local playlist storage to [accountKey], preserving each account's data separately.
  Future<void> switchAccount(String accountKey) async {
    if (_activeAccountKey == accountKey && _storageFile != null) return;
    await _persist();
    _activeAccountKey = accountKey;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      final accountDir = Directory('${docDir.path}/accounts/$_activeAccountKey');
      await accountDir.create(recursive: true);
      _storageFile = File('${accountDir.path}/user_playlists.json');
      _playlists.clear();
      await _loadPersistedPlaylists();
      notifyListeners();
    } catch (e) {
      debugPrint('[PlaylistService] Switch account error: $e');
    }
  }

  /// Finds a specific playlist by its ID.
  PlaylistModel? getPlaylist(String id) {
    try {
      return _playlists.firstWhere((PlaylistModel p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  /// Creates a new custom playlist with the specified [name].
  Future<PlaylistModel> createPlaylist(String name) async {
    final trimmedName = name.trim().isEmpty ? 'My Playlist' : name.trim();
    final newPlaylist = PlaylistModel(
      id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
      name: trimmedName,
      createdAt: DateTime.now(),
      songs: <SongModel>[],
    );

    _playlists.insert(0, newPlaylist);
    await _persist();
    notifyListeners();
    return newPlaylist;
  }

  /// Imports an entire remote playlist into the user's custom playlists.
  Future<PlaylistModel> importPlaylist({
    required String name,
    required List<SongModel> songs,
    String? author,
    String? customThumbnailUrl,
  }) async {
    final trimmedName = name.trim().isEmpty ? 'Imported Playlist' : name.trim();
    final newPlaylist = PlaylistModel(
      id: 'pl_${DateTime.now().millisecondsSinceEpoch}',
      name: trimmedName,
      author: author,
      customThumbnailUrl: customThumbnailUrl,
      createdAt: DateTime.now(),
      songs: List<SongModel>.from(songs),
    );

    _playlists.insert(0, newPlaylist);
    await _persist();
    notifyListeners();
    return newPlaylist;
  }

  /// Inserts a playlist restored from cloud sync, or merges any missing songs
  /// into the existing local playlist with the same [PlaylistModel.id].
  Future<bool> upsertCloudPlaylist(PlaylistModel cloudPlaylist) async {
    final int existingIndex = _playlists.indexWhere(
      (PlaylistModel p) => p.id == cloudPlaylist.id,
    );
    if (existingIndex == -1) {
      _playlists.add(cloudPlaylist);
      await _persist();
      notifyListeners();
      return true;
    }

    final PlaylistModel local = _playlists[existingIndex];
    final Set<String> existingSongIds = local.songs
        .map((SongModel s) => s.id)
        .toSet();
    final List<SongModel> missingSongs = cloudPlaylist.songs
        .where((SongModel s) => !existingSongIds.contains(s.id))
        .toList();

    if (missingSongs.isEmpty) {
      return false;
    }

    _playlists[existingIndex] = local.copyWith(
      songs: <SongModel>[...local.songs, ...missingSongs],
    );
    await _persist();
    notifyListeners();
    return true;
  }

  /// Clears all locally stored custom playlists (used when switching accounts).
  Future<void> clearAllPlaylists() async {
    if (_playlists.isEmpty) return;
    _playlists.clear();
    await _persist();
    notifyListeners();
  }

  /// Deletes a playlist by its [id].
  Future<bool> deletePlaylist(String id) async {
    final index = _playlists.indexWhere((PlaylistModel p) => p.id == id);
    if (index == -1) return false;

    _playlists.removeAt(index);
    await _persist();
    onPlaylistDeleted?.call(id);
    notifyListeners();
    return true;
  }

  /// Renames an existing playlist.
  Future<bool> renamePlaylist(String id, String newName) async {
    final index = _playlists.indexWhere((PlaylistModel p) => p.id == id);
    if (index == -1) return false;

    final trimmed = newName.trim();
    if (trimmed.isEmpty) return false;

    _playlists[index] = _playlists[index].copyWith(name: trimmed);
    await _persist();
    notifyListeners();
    return true;
  }

  /// Adds a song to an existing playlist.
  /// Returns `true` if added, or `false` if track is already in playlist or not found.
  Future<bool> addSongToPlaylist(String playlistId, SongModel song) async {
    final index = _playlists.indexWhere((PlaylistModel p) => p.id == playlistId);
    if (index == -1) return false;

    final playlist = _playlists[index];
    final alreadyExists = playlist.songs.any((SongModel s) => s.id == song.id);
    if (alreadyExists) return false;

    final updatedSongs = List<SongModel>.from(playlist.songs)..add(song);
    _playlists[index] = playlist.copyWith(songs: updatedSongs);
    await _persist();
    notifyListeners();
    return true;
  }

  /// Removes a song from an existing playlist.
  Future<bool> removeSongFromPlaylist(
    String playlistId,
    String songId,
  ) async {
    final index = _playlists.indexWhere((PlaylistModel p) => p.id == playlistId);
    if (index == -1) return false;

    final playlist = _playlists[index];
    final updatedSongs =
        playlist.songs.where((SongModel s) => s.id != songId).toList();

    _playlists[index] = playlist.copyWith(songs: updatedSongs);
    await _persist();
    notifyListeners();
    return true;
  }

  /// Checks whether a song is already present in a given playlist.
  bool isSongInPlaylist(String playlistId, String songId) {
    final playlist = getPlaylist(playlistId);
    if (playlist == null) return false;
    return playlist.songs.any((SongModel s) => s.id == songId);
  }

  /// Reads playlists from disk into memory.
  Future<void> _loadPersistedPlaylists() async {
    if (_storageFile == null || !await _storageFile!.exists()) return;

    try {
      final content = await _storageFile!.readAsString();
      if (content.trim().isEmpty) return;

      final dynamic decoded = jsonDecode(content);
      if (decoded is List) {
        _playlists.clear();
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            _playlists.add(PlaylistModel.fromMap(item));
          }
        }
      }
    } catch (e) {
      debugPrint('[PlaylistService] Failed to load playlists: $e');
    }
  }

  /// Writes playlists to disk atomically in JSON format to prevent corruption on sudden termination.
  Future<void> _persist() async {
    if (_storageFile == null) return;

    try {
      final serialized =
          _playlists.map((PlaylistModel p) => p.toMap()).toList();
      final content = jsonEncode(serialized);
      final tempFile = File('${_storageFile!.path}.tmp');
      await tempFile.writeAsString(content, flush: true);
      if (await _storageFile!.exists()) {
        await _storageFile!.delete();
      }
      await tempFile.rename(_storageFile!.path);
    } catch (e) {
      debugPrint('[PlaylistService] Failed to persist playlists: $e');
    }
  }
}
