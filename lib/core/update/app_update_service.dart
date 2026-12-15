import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'app_update_dialog.dart';
import 'app_update_info.dart';
import 'fcm_update_service.dart';

/// Service managing Over-The-Air (OTA) in-app updates sourced from GitHub Releases.
class AppUpdateService {
  /// GitHub repository owner account.
  static const String githubOwner = 'Manikants98';

  /// GitHub repository project name.
  static const String githubRepo = 'google_music';

  /// Active application semantic version name.
  static const String currentAppVersion = '1.0.9-beta.7';

  /// Cached version string initialized from package or fallback.
  static String _cachedVersion = currentAppVersion;

  /// Version tag that user explicitly dismissed with "Later" in the active session.
  static String? _dismissedVersion;

  /// Version tag for which a system update notification has already been dispatched.
  static String? _lastNotifiedVersion;

  static const String _notifEnabledKey = 'update_notifications_enabled';
  static const String _lastCheckedKey = 'update_last_checked_ms';

  static Future<File> _prefsFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/update_prefs.json');
  }

  static Future<Map<String, dynamic>> _readPrefs() async {
    try {
      final file = await _prefsFile();
      if (!await file.exists()) return <String, dynamic>{};
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? decoded
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<void> _writePrefs(Map<String, dynamic> data) async {
    try {
      final file = await _prefsFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  /// Returns whether update notifications are enabled (defaults to true).
  static Future<bool> getUpdateNotificationEnabled() async {
    final prefs = await _readPrefs();
    final value = prefs[_notifEnabledKey];
    return value is bool ? value : true;
  }

  /// Persists whether update notifications should be shown on new releases.
  static Future<void> setUpdateNotificationEnabled(bool enabled) async {
    final prefs = await _readPrefs();
    prefs[_notifEnabledKey] = enabled;
    await _writePrefs(prefs);
    unawaited(FcmUpdateService.syncTopicSubscriptions(enabled: enabled));
  }

  /// Returns the timestamp of the last completed update check, if available.
  static Future<DateTime?> getLastCheckedAt() async {
    final prefs = await _readPrefs();
    final ms = prefs[_lastCheckedKey];
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }

  static Future<void> _saveLastCheckedAt(DateTime timestamp) async {
    final prefs = await _readPrefs();
    prefs[_lastCheckedKey] = timestamp.millisecondsSinceEpoch;
    await _writePrefs(prefs);
  }

  /// Marks a version as dismissed for automatic prompts during the active session.
  static void dismissVersion(String version) {
    _dismissedVersion = version;
  }

  /// Platform channel communicating with Android native package installer and version metadata.
  static const MethodChannel _channel = MethodChannel(
    'com.mkx.google_music/download_notification',
  );

  /// Dispatches a native Android system notification announcing a newly available update.
  static Future<void> showSystemNotification({
    required String version,
    required String title,
    String changelog = '',
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(
        'showUpdateNotification',
        <String, Object>{
          'version': version,
          'title': title,
          'changelog': changelog,
        },
      );
    } catch (_) {}
  }

  /// Syncs the beta channel preference to Android native background update checks
  /// and Firebase Cloud Messaging update topic subscriptions.
  static Future<void> syncPreferences({required bool includeBeta}) async {
    unawaited(FcmUpdateService.syncTopicSubscriptions(includeBeta: includeBeta));
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(
        'setUpdatePreferences',
        <String, Object>{'includeBeta': includeBeta},
      );
    } catch (_) {}
  }

  static List<String>? _cachedAbis;

  /// Retrieves the active version name from Android package manager or cached fallback.
  static Future<String> getAppVersion() async {
    try {
      final String? version = await _channel.invokeMethod<String>(
        'getAppVersion',
      );
      if (version != null && version.isNotEmpty) {
        _cachedVersion = version;
        return version;
      }
    } catch (_) {}
    return _cachedVersion;
  }

  /// Retrieves the ordered list of Android ABIs supported by the current device.
  static Future<List<String>> getSupportedAbis() async {
    if (_cachedAbis != null) {
      return _cachedAbis!;
    }
    try {
      final abis = await _channel.invokeListMethod<String>('getSupportedAbis');
      if (abis != null && abis.isNotEmpty) {
        _cachedAbis = abis;
        return abis;
      }
    } catch (_) {}
    return const <String>[];
  }

  /// Selects the best matching APK asset for [supportedAbis], falling back to a universal APK.
  static Map<String, dynamic>? _selectBestApkAsset(
    List<dynamic> assets,
    List<String> supportedAbis,
  ) {
    final apkAssets = <Map<String, dynamic>>[];
    for (final asset in assets) {
      if (asset is Map<String, dynamic>) {
        final name = (asset['name'] ?? '').toString().toLowerCase();
        if (name.endsWith('.apk')) {
          apkAssets.add(asset);
        }
      }
    }
    if (apkAssets.isEmpty) return null;

    for (final abi in supportedAbis) {
      final lowerAbi = abi.toLowerCase();
      for (final asset in apkAssets) {
        final name = (asset['name'] ?? '').toString().toLowerCase();
        if (name.contains('-$lowerAbi.apk') ||
            name.contains('_$lowerAbi.apk') ||
            name.contains(lowerAbi)) {
          return asset;
        }
      }
    }

    for (final asset in apkAssets) {
      final name = (asset['name'] ?? '').toString().toLowerCase();
      if (name == 'google_music.apk' ||
          name.contains('universal') ||
          (!name.contains('arm64-v8a') &&
              !name.contains('armeabi-v7a') &&
              !name.contains('x86_64'))) {
        return asset;
      }
    }

    return apkAssets.first;
  }

  /// Compares two semver strings (e.g. '1.0.1' vs '1.0.0', '1.0.7-beta.13' vs '1.0.7-beta.9').
  /// Returns 1 if v1 > v2, -1 if v1 < v2, and 0 if equal.
  static int compareVersions(String v1, String v2) {
    final clean1 = v1.replaceAll(RegExp(r'^[vV]'), '').split('+').first.trim();
    final clean2 = v2.replaceAll(RegExp(r'^[vV]'), '').split('+').first.trim();

    final base1 = clean1.split('-').first;
    final base2 = clean2.split('-').first;

    final parts1 = base1.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final parts2 = base2.split('.').map((e) => int.tryParse(e) ?? 0).toList();

    final maxLen = parts1.length > parts2.length
        ? parts1.length
        : parts2.length;
    for (int i = 0; i < maxLen; i++) {
      final p1 = i < parts1.length ? parts1[i] : 0;
      final p2 = i < parts2.length ? parts2[i] : 0;
      if (p1 > p2) return 1;
      if (p1 < p2) return -1;
    }

    if (clean1 != clean2) {
      final isPre1 = clean1.contains('-');
      final isPre2 = clean2.contains('-');
      if (!isPre1 && isPre2) return 1;
      if (isPre1 && !isPre2) return -1;

      final pre1 = clean1.substring(clean1.indexOf('-') + 1).split('.');
      final pre2 = clean2.substring(clean2.indexOf('-') + 1).split('.');
      final maxPre = pre1.length > pre2.length ? pre1.length : pre2.length;
      for (int i = 0; i < maxPre; i++) {
        final s1 = i < pre1.length ? pre1[i] : '';
        final s2 = i < pre2.length ? pre2[i] : '';
        final n1 = int.tryParse(s1);
        final n2 = int.tryParse(s2);
        if (n1 != null && n2 != null) {
          if (n1 > n2) return 1;
          if (n1 < n2) return -1;
        } else {
          final cmp = s1.compareTo(s2);
          if (cmp != 0) return cmp > 0 ? 1 : -1;
        }
      }
    }

    return 0;
  }

  /// Parses a single GitHub Release JSON object into [AppUpdateInfo] if it includes an APK asset.
  static AppUpdateInfo? _parseReleaseInfo(
    Map<String, dynamic> releaseData, {
    List<String> supportedAbis = const <String>[],
  }) {
    final tagName = (releaseData['tag_name'] ?? '').toString();
    if (tagName.isEmpty) return null;

    final assets = releaseData['assets'];
    if (assets is! List || assets.isEmpty) return null;

    final selectedAsset = _selectBestApkAsset(assets, supportedAbis);
    if (selectedAsset == null) return null;

    final apkDownloadUrl = selectedAsset['browser_download_url']?.toString();
    final rawSize = selectedAsset['size'];
    final int apkSize = rawSize is num ? rawSize.toInt() : 0;

    if (apkDownloadUrl == null || apkDownloadUrl.isEmpty) return null;

    final title = (releaseData['name'] ?? tagName).toString();
    final body =
        (releaseData['body'] ?? 'Performance improvements and bug fixes.')
            .toString();
    final isPrerelease =
        releaseData['prerelease'] == true ||
        tagName.toLowerCase().contains('beta');
    final rawPublished = releaseData['published_at']?.toString();
    final publishedAt = rawPublished != null
        ? DateTime.tryParse(rawPublished)
        : null;

    return AppUpdateInfo(
      version: tagName.replaceAll(RegExp(r'^[vV]'), ''),
      title: title,
      changelog: body,
      downloadUrl: apkDownloadUrl,
      fileSizeBytes: apkSize,
      publishedAt: publishedAt,
      isBeta: isPrerelease,
    );
  }

  /// Fetches installed version, latest channel release, latest stable release, and release history.
  static Future<AppUpdateOverview?> fetchReleaseOverview({
    bool includeBeta = false,
  }) async {
    AppUpdateOverview.versionComparator = compareVersions;
    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/$githubOwner/$githubRepo/releases?per_page=15',
      );
      final response = await http
          .get(
            uri,
            headers: const <String, String>{
              'Accept': 'application/vnd.github.v3+json',
              'User-Agent': 'GoogleMusic-AppUpdater',
            },
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) {
        return null;
      }

      final currentVer = await getAppVersion();
      final supportedAbis = await getSupportedAbis();
      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! List) return null;

      final List<AppUpdateInfo> allReleases = <AppUpdateInfo>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final parsed = _parseReleaseInfo(item, supportedAbis: supportedAbis);
          if (parsed != null) {
            allReleases.add(parsed);
          }
        }
      }

      AppUpdateInfo? latestForChannel;
      AppUpdateInfo? latestStable;

      for (final info in allReleases) {
        if (!info.isBeta) {
          if (latestStable == null ||
              compareVersions(info.version, latestStable.version) > 0) {
            latestStable = info;
          }
        }
        if (includeBeta || !info.isBeta) {
          if (latestForChannel == null ||
              compareVersions(info.version, latestForChannel.version) > 0) {
            latestForChannel = info;
          }
        }
      }

      if (!includeBeta &&
          latestForChannel != null &&
          compareVersions(latestForChannel.version, currentVer) < 0) {
        for (final info in allReleases) {
          if (compareVersions(info.version, currentVer) == 0) {
            latestForChannel = info;
            break;
          }
        }
      }

      final recentReleases = includeBeta
          ? allReleases
          : allReleases.where((r) => !r.isBeta).toList();

      final now = DateTime.now();
      unawaited(_saveLastCheckedAt(now));

      return AppUpdateOverview(
        currentVersion: currentVer,
        latestForChannel: latestForChannel,
        latestStable: latestStable,
        recentReleases: recentReleases,
        checkedAt: now,
      );
    } catch (e) {
      debugPrint('[AppUpdateService] Fetch overview error: $e');
      return null;
    }
  }

  /// Queries the public GitHub Releases API to discover newly published APK versions.
  /// When [includeBeta] is true, evaluates both stable and beta releases.
  /// When [includeBeta] is false, queries only formal latest stable releases.
  static Future<AppUpdateInfo?> checkForUpdate({
    bool includeBeta = false,
  }) async {
    try {
      final uri = includeBeta
          ? Uri.parse(
              'https://api.github.com/repos/$githubOwner/$githubRepo/releases',
            )
          : Uri.parse(
              'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest',
            );

      final response = await http
          .get(
            uri,
            headers: const <String, String>{
              'Accept': 'application/vnd.github.v3+json',
              'User-Agent': 'GoogleMusic-AppUpdater',
            },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        return null;
      }

      final currentVer = await getAppVersion();
      final dynamic decoded = jsonDecode(response.body);
      Map<String, dynamic>? releaseData;

      if (includeBeta && decoded is List && decoded.isNotEmpty) {
        String? bestTag;
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final tag = (item['tag_name'] ?? '').toString();
            if (tag.isEmpty) continue;
            final assets = item['assets'];
            final hasApk = assets is List &&
                assets.any(
                  (a) =>
                      a is Map<String, dynamic> &&
                      (a['name'] ?? '').toString().toLowerCase().endsWith(
                        '.apk',
                      ),
                );
            if (!hasApk) continue;
            if (compareVersions(tag, bestTag ?? currentVer) > 0) {
              bestTag = tag;
              releaseData = item;
            }
          }
        }
      } else if (!includeBeta && decoded is Map<String, dynamic>) {
        final tag = (decoded['tag_name'] ?? '').toString();
        final isPre = decoded['prerelease'] == true ||
            tag.toLowerCase().contains('beta');
        if (!isPre) {
          releaseData = decoded;
        }
      }

      if (releaseData == null) {
        return null;
      }

      final tagName = (releaseData['tag_name'] ?? '').toString();
      final title = (releaseData['name'] ?? tagName).toString();
      final body =
          (releaseData['body'] ?? 'Performance improvements and bug fixes.')
              .toString();
      final isPrerelease =
          releaseData['prerelease'] == true ||
          tagName.toLowerCase().contains('beta');
      final rawPublished = releaseData['published_at']?.toString();
      final publishedAt = rawPublished != null
          ? DateTime.tryParse(rawPublished)
          : null;

      final isNewer = compareVersions(tagName, currentVer) > 0;
      if (!isNewer) {
        return null;
      }

      if (Platform.isIOS) {
        // On iOS, APK packages cannot be installed.
        return null;
      }

      final assets = releaseData['assets'];
      if (assets is! List || assets.isEmpty) {
        return null;
      }

      final supportedAbis = await getSupportedAbis();
      final selectedAsset = _selectBestApkAsset(assets, supportedAbis);
      if (selectedAsset == null) {
        return null;
      }

      final apkDownloadUrl = selectedAsset['browser_download_url']?.toString();
      final rawSize = selectedAsset['size'];
      final int apkSize = rawSize is num ? rawSize.toInt() : 0;

      if (apkDownloadUrl == null || apkDownloadUrl.isEmpty) {
        return null;
      }

      return AppUpdateInfo(
        version: tagName.replaceAll(RegExp(r'^[vV]'), ''),
        title: title,
        changelog: body,
        downloadUrl: apkDownloadUrl,
        fileSizeBytes: apkSize,
        publishedAt: publishedAt,
        isBeta: isPrerelease,
      );
    } catch (e) {
      debugPrint('[AppUpdateService] Check update error: $e');
      return null;
    }
  }

  /// Streams [updateInfo.downloadUrl] into [destination] with progress callbacks.
  static Future<bool> _downloadApkToFile({
    required AppUpdateInfo updateInfo,
    required File destination,
    required void Function(double progress, int downloadedBytes, int totalBytes)
    onProgress,
  }) async {
    http.Client? client;
    try {
      if (!await destination.parent.exists()) {
        await destination.parent.create(recursive: true);
      }
      if (await destination.exists()) {
        await destination.delete();
      }

      client = http.Client();
      final request = http.Request('GET', Uri.parse(updateInfo.downloadUrl));
      request.headers['User-Agent'] = 'GoogleMusic-AppUpdater';

      final response = await client.send(request);
      if (response.statusCode != 200) {
        return false;
      }

      final totalBytes = response.contentLength ?? updateInfo.fileSizeBytes;
      var receivedBytes = 0;

      final sink = destination.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0) {
          final progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
          onProgress(progress, receivedBytes, totalBytes);
        }
      }

      await sink.flush();
      await sink.close();

      onProgress(1.0, receivedBytes, totalBytes);
      return true;
    } catch (e) {
      debugPrint('[AppUpdateService] Download error: $e');
      return false;
    } finally {
      client?.close();
    }
  }

  /// Downloads the specified release APK file with progress reporting and initiates native package install.
  static Future<bool> downloadAndInstall({
    required AppUpdateInfo updateInfo,
    required void Function(double progress, int downloadedBytes, int totalBytes)
    onProgress,
  }) async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final apkFile = File(
        '${cacheDir.path}/updates/google_music_${updateInfo.version}.apk',
      );
      final downloaded = await _downloadApkToFile(
        updateInfo: updateInfo,
        destination: apkFile,
        onProgress: onProgress,
      );
      if (!downloaded) return false;

      final result = await _channel.invokeMethod<bool>(
        'installApk',
        <String, Object>{'filePath': apkFile.path},
      );

      return result == true;
    } catch (e) {
      debugPrint('[AppUpdateService] Install error: $e');
      return false;
    }
  }

  /// Downloads an APK (such as a stable downgrade build) into the device Downloads directory.
  /// Returns the saved file path on success, or null on failure.
  static Future<String?> downloadApkToDownloads({
    required AppUpdateInfo updateInfo,
    required void Function(double progress, int downloadedBytes, int totalBytes)
    onProgress,
  }) async {
    try {
      Directory targetDir = Directory('/storage/emulated/0/Download');
      if (!await targetDir.exists()) {
        final fallback = await getExternalStorageDirectory();
        targetDir = fallback ?? await getTemporaryDirectory();
      }

      final apkFile = File(
        '${targetDir.path}/google_music_${updateInfo.version}.apk',
      );
      final downloaded = await _downloadApkToFile(
        updateInfo: updateInfo,
        destination: apkFile,
        onProgress: onProgress,
      );
      return downloaded ? apkFile.path : null;
    } catch (e) {
      debugPrint('[AppUpdateService] Downgrade download error: $e');
      return null;
    }
  }

  /// Initiates update check with UI prompts: silent on app start, or explicit toast on manual check.
  static Future<void> checkAndPrompt(
    BuildContext context, {
    bool manual = false,
    bool includeBeta = false,
  }) async {
    final update = await checkForUpdate(includeBeta: includeBeta);
    if (!context.mounted) return;

    if (update != null) {
      final notificationsEnabled = await getUpdateNotificationEnabled();
      if (!context.mounted) return;
      if (notificationsEnabled && _lastNotifiedVersion != update.version) {
        _lastNotifiedVersion = update.version;
        unawaited(
          showSystemNotification(
            version: update.version,
            title: update.title,
            changelog: update.changelog,
          ),
        );
      }
      if (!manual && _dismissedVersion == update.version) {
        return;
      }
      AppUpdateDialog.show(context, update);
    } else if (manual) {
      final currentVer = await getAppVersion();
      if (!context.mounted) return;
      final theme = Theme.of(context);
      final colorScheme = theme.colorScheme;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: colorScheme.surfaceContainerHighest,
          elevation: 8,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          content: Row(
            children: <Widget>[
              Icon(
                Icons.check_circle_rounded,
                color: colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Google Music is up to date (v$currentVer)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }
}
