/// Model representing an available application update released on GitHub.
class AppUpdateInfo {
  /// Semantic version string of the release (e.g. '1.0.1').
  final String version;

  /// Display headline or release title.
  final String title;

  /// Changelog or release notes in markdown format.
  final String changelog;

  /// Direct browser download URL for the .apk asset file.
  final String downloadUrl;

  /// File size of the APK asset in bytes.
  final int fileSizeBytes;

  /// Timestamp when release was published.
  final DateTime? publishedAt;

  /// Whether this update is a pre-release or beta build.
  final bool isBeta;

  /// Creates an application update information container.
  const AppUpdateInfo({
    required this.version,
    required this.title,
    required this.changelog,
    required this.downloadUrl,
    required this.fileSizeBytes,
    this.publishedAt,
    this.isBeta = false,
  });

  /// Formatted file size string (e.g. '58.2 MB').
  String get formattedFileSize {
    if (fileSizeBytes <= 0) return '0 B';
    if (fileSizeBytes < 1024 * 1024) {
      final kb = (fileSizeBytes / 1024).toStringAsFixed(1);
      return '$kb KB';
    }
    final mb = (fileSizeBytes / (1024 * 1024)).toStringAsFixed(1);
    return '$mb MB';
  }
}

/// Snapshot of installed version, latest channel release, stable fallback, and release history.
class AppUpdateOverview {
  /// Currently installed semantic version string.
  final String currentVersion;

  /// Latest release matching the active channel (Stable-only or Stable + Beta).
  final AppUpdateInfo? latestForChannel;

  /// Latest formal non-prerelease stable build, used for display or downgrade.
  final AppUpdateInfo? latestStable;

  /// Recent releases fetched from GitHub (filtered by channel when on Stable).
  final List<AppUpdateInfo> recentReleases;

  /// Timestamp when this overview was fetched.
  final DateTime checkedAt;

  /// Creates an update overview snapshot.
  const AppUpdateOverview({
    required this.currentVersion,
    required this.latestForChannel,
    required this.latestStable,
    required this.recentReleases,
    required this.checkedAt,
  });

  /// Whether [latestForChannel] is strictly newer than [currentVersion].
  bool get isUpdateAvailable =>
      latestForChannel != null &&
      isNewerVersion(latestForChannel!.version, currentVersion);

  /// Whether [currentVersion] is ahead of [latestStable] (e.g. running a Beta build).
  bool get canDowngradeToStable =>
      latestStable != null &&
      isNewerVersion(currentVersion, latestStable!.version);

  /// Compares semantic version strings via simple delegate assigned by service.
  static int Function(String v1, String v2)? versionComparator;

  /// Returns true when [candidate] is strictly newer than [baseline].
  static bool isNewerVersion(String candidate, String baseline) {
    final cmp = versionComparator?.call(candidate, baseline) ?? 0;
    return cmp > 0;
  }
}
