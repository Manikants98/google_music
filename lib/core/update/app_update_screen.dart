import 'dart:async';

import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../audio/music_player_controller.dart';
import 'app_update_info.dart';
import 'app_update_service.dart';
import 'changelog_screen.dart';

/// Dedicated Material 3 Expressive screen for managing app updates, channels, and changelogs.
class AppUpdateScreen extends StatefulWidget {
  /// Whether to immediately start downloading the latest release once loaded.
  final bool autoStartDownload;

  /// Creates the dedicated app updates screen.
  const AppUpdateScreen({super.key, this.autoStartDownload = false});

  /// Navigates to [AppUpdateScreen] using the provided [context].
  static Future<void> show(
    BuildContext context, {
    bool autoStartDownload = false,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AppUpdateScreen(autoStartDownload: autoStartDownload),
      ),
    );
  }

  @override
  State<AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<AppUpdateScreen> {
  AppUpdateOverview? _overview;
  String _currentVersion = AppUpdateService.currentAppVersion;
  DateTime? _lastCheckedAt;
  bool _notificationsEnabled = true;
  bool _isChecking = false;
  bool _isDownloading = false;
  bool _isDowngradeDownload = false;
  bool _autoDownloadTriggered = false;
  double _progress = 0.0;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _loadInitialState();
  }

  /// Loads cached preferences, installed version, and fetches release overview.
  Future<void> _loadInitialState() async {
    final controller = context.read<MusicPlayerController>();
    await controller.initialize();
    final results = await Future.wait<Object?>(<Future<Object?>>[
      AppUpdateService.getAppVersion(),
      AppUpdateService.getUpdateNotificationEnabled(),
      AppUpdateService.getLastCheckedAt(),
    ]);
    if (!mounted) return;
    setState(() {
      _currentVersion = (results[0] as String?) ?? _currentVersion;
      _notificationsEnabled = (results[1] as bool?) ?? true;
      _lastCheckedAt = results[2] as DateTime?;
    });
    await _checkForUpdates();
    if (widget.autoStartDownload && !_autoDownloadTriggered && mounted) {
      _autoDownloadTriggered = true;
      final latest = _overview?.latestForChannel;
      if (latest != null) {
        unawaited(_downloadLatestRelease(latest));
      }
    }
  }

  /// Queries GitHub Releases for the currently selected update channel.
  Future<void> _checkForUpdates({bool showFeedback = false}) async {
    if (_isChecking) return;
    final controller = context.read<MusicPlayerController>();
    setState(() {
      _isChecking = true;
      _statusError = null;
    });

    final overview = await AppUpdateService.fetchReleaseOverview(
      includeBeta: controller.isBetaChannelEnabled,
    );

    if (!mounted) return;
    setState(() {
      _isChecking = false;
      if (overview != null) {
        _overview = overview;
        _currentVersion = overview.currentVersion;
        _lastCheckedAt = overview.checkedAt;
      } else {
        _statusError = 'Unable to reach GitHub Releases. Check your network.';
      }
    });

    if (showFeedback && overview != null && mounted) {
      final msg = overview.isUpdateAvailable
          ? 'Update v${overview.latestForChannel!.version} is available'
          : 'You are on the latest release (v${overview.currentVersion})';
      _showDynamicSnackBar(msg, Icons.check_circle_rounded);
    }
  }

  /// Downloads and invokes the Android package installer for [release].
  Future<void> _downloadLatestRelease(AppUpdateInfo release) async {
    if (_isDownloading) return;
    setState(() {
      _isDownloading = true;
      _isDowngradeDownload = false;
      _statusError = null;
      _progress = 0.0;
      _downloadedBytes = 0;
      _totalBytes = release.fileSizeBytes;
    });

    final success = await AppUpdateService.downloadAndInstall(
      updateInfo: release,
      onProgress: (progress, downloaded, total) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
          _downloadedBytes = downloaded;
          _totalBytes = total;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _isDownloading = false;
      if (!success) {
        _statusError =
            'Download or installation could not start. Please retry.';
      }
    });
  }

  /// Confirms and downloads the last stable APK into Downloads for manual downgrade.
  Future<void> _promptAndDownloadStableDowngrade(AppUpdateInfo stable) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colorScheme = theme.colorScheme;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text('Downgrade to Last Stable'),
          content: SizedBox(
            width: double.maxFinite,
            child: Text(
              'Android blocks installing an older version directly over a newer build.\n\n'
              'We will save v${stable.version} (${stable.formattedFileSize}) to your Downloads folder. '
              'To complete the downgrade, uninstall the current Beta build and tap the saved APK in Downloads.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ),
          actions: <Widget>[
            M3EButton(
              decoration: const M3EButtonDecoration(
                haptic: M3EHapticFeedback.light,
              ),
              style: M3EButtonStyle.text,
              size: M3EButtonSize.sm,
              label: const Text('Cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            const SizedBox(width: 8),
            M3EButton(
              decoration: const M3EButtonDecoration(
                haptic: M3EHapticFeedback.light,
              ),
              style: M3EButtonStyle.tonal,
              size: M3EButtonSize.sm,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download Stable'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isDownloading = true;
      _isDowngradeDownload = true;
      _statusError = null;
      _progress = 0.0;
      _downloadedBytes = 0;
      _totalBytes = stable.fileSizeBytes;
    });

    final savedPath = await AppUpdateService.downloadApkToDownloads(
      updateInfo: stable,
      onProgress: (progress, downloaded, total) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
          _downloadedBytes = downloaded;
          _totalBytes = total;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _isDownloading = false;
      _isDowngradeDownload = false;
    });

    if (savedPath == null) {
      setState(() {
        _statusError = 'Failed to save stable APK to Downloads.';
      });
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Stable APK Saved'),
        content: SizedBox(
          width: double.maxFinite,
          child: Text(
            'Saved v${stable.version} to:\n$savedPath\n\n'
            'Uninstall the current Beta version, then open this APK from your file manager to install.',
          ),
        ),
        actions: <Widget>[
          M3EButton(
            decoration: const M3EButtonDecoration(
              haptic: M3EHapticFeedback.light,
            ),
            style: M3EButtonStyle.tonal,
            size: M3EButtonSize.sm,
            label: const Text('Got it'),
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );
  }

  /// Confirms switching to the Beta channel with an explanation of both channels.
  Future<void> _handleChannelSelection(
    MusicPlayerController controller,
    bool enableBeta,
  ) async {
    if (controller.isBetaChannelEnabled == enableBeta) return;
    M3EHaptics.trigger(M3EHapticFeedback.light);

    if (enableBeta) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final theme = Theme.of(dialogContext);
          final colorScheme = theme.colorScheme;
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text('Switch to Beta Channel?'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Google Music distributes builds across two release channels:',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Stable Builds',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Published via official GitHub Releases after full verification. '
                      'Focused on reliable playback, consistent audio quality, and smooth everyday performance. '
                      'Recommended for most listeners.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Beta Builds',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: controller.dynamicAccentColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Early-access pre-releases built to preview upcoming features, audio improvements, and UI updates before they reach Stable.\n\n'
                      'Beta releases are intended for testing and early feedback. Temporary bugs, visual rough edges, or experimental changes may occur, and full stability is not guaranteed.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Distribution & Data Note',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Packages are fetched directly from official GitHub Releases using the same app signature, so your preferences, liked songs, and beta settings stay intact across updates.\n\n'
                      'By continuing, you acknowledge that Beta builds may be less stable and choose to test them at your own discretion.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              M3EButton(
                decoration: const M3EButtonDecoration(
                  haptic: M3EHapticFeedback.light,
                ),
                style: M3EButtonStyle.text,
                size: M3EButtonSize.sm,
                label: const Text('Cancel'),
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
              const SizedBox(width: 8),
              M3EButton(
                decoration: const M3EButtonDecoration(
                  haptic: M3EHapticFeedback.light,
                ),
                style: M3EButtonStyle.tonal,
                size: M3EButtonSize.sm,
                label: const Text('Enable Beta'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) return;
    }

    controller.setBetaChannel(enableBeta);
    await _checkForUpdates();
  }

  /// Displays a floating dynamic-accent snackbar matching the Settings pattern.
  void _showDynamicSnackBar(String message, IconData icon) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accent = context.read<MusicPlayerController>().dynamicAccentColor;

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Color.alphaBlend(
          accent.withValues(alpha: isDark ? 0.12 : 0.08),
          colorScheme.surfaceContainerHighest,
        ),
        elevation: 8,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        duration: const Duration(seconds: 2),
        content: Row(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: accent, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Formats byte count as megabytes.
  String _formatMb(int bytes) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// Formats the last-checked timestamp into a concise readable label.
  String _formatLastChecked(DateTime? dt) {
    if (dt == null) return 'Not checked yet';
    final local = dt.toLocal();
    const months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '${local.day} ${months[local.month - 1]}, $hour12:$minute $period';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final controller = context.watch<MusicPlayerController>();
    final accent = controller.dynamicAccentColor;
    final isDesktop = MediaQuery.sizeOf(context).width > 850;
    final hPad = isDesktop ? 24.0 : 14.0;

    final cardBg = Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.05 : 0.03),
      colorScheme.surfaceContainerLow,
    ).withValues(alpha: 1.0);
    final tonalBg = Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.34 : 0.20),
      colorScheme.surfaceContainerHighest,
    ).withValues(alpha: 1.0);
    final tonalFg = isDark
        ? Colors.white.withValues(alpha: 0.94)
        : colorScheme.onSurface;
    final subtleButtonBg = colorScheme.surfaceContainerHigh.withValues(
      alpha: 1.0,
    );

    final isBetaChannel = controller.isBetaChannelEnabled;
    final isRunningBeta = _currentVersion.toLowerCase().contains('beta');
    final overview = _overview;
    final latestForChannel = overview?.latestForChannel;
    final latestStable = overview?.latestStable;
    final isUpdateAvailable = overview?.isUpdateAvailable ?? false;
    final canDowngrade = overview?.canDowngradeToStable ?? false;

    return Scaffold(
      backgroundColor: colorScheme.surface.withValues(alpha: 1.0),
      appBar: AppBar(
        backgroundColor: colorScheme.surface.withValues(alpha: 1.0),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 40),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Updates',
                  style: theme.textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isBetaChannel
                      ? 'Beta & stable releases and release notes'
                      : 'Stable releases and release notes',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _buildVersionCard(
            theme: theme,
            colorScheme: colorScheme,
            cardBg: cardBg,
            tonalBg: tonalBg,
            tonalFg: tonalFg,
            isRunningBeta: isRunningBeta,
            latestForChannel: latestForChannel,
            isUpdateAvailable: isUpdateAvailable,
          ),
          const SizedBox(height: 16),
          _buildActionsCard(
            context: context,
            theme: theme,
            colorScheme: colorScheme,
            cardBg: cardBg,
            tonalBg: tonalBg,
            tonalFg: tonalFg,
            subtleButtonBg: subtleButtonBg,
            accent: accent,
            isBetaChannel: isBetaChannel,
            latestForChannel: latestForChannel,
            latestStable: latestStable,
            isUpdateAvailable: isUpdateAvailable,
            canDowngrade: canDowngrade,
          ),
          const SizedBox(height: 14),
          Center(
            child: Text(
              'Last checked: ${_formatLastChecked(_lastCheckedAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (_statusError != null) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    color: colorScheme.onErrorContainer,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _statusError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          _buildPreferencesCard(
            controller: controller,
            theme: theme,
            colorScheme: colorScheme,
            cardBg: cardBg,
            tonalBg: tonalBg,
            tonalFg: tonalFg,
            subtleButtonBg: subtleButtonBg,
            accent: accent,
            isBetaChannel: isBetaChannel,
          ),
        ],
      ),
    );
  }

  /// Builds the calm muted-tonal version card with soft circular icon badge.
  Widget _buildVersionCard({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color cardBg,
    required Color tonalBg,
    required Color tonalFg,
    required bool isRunningBeta,
    required AppUpdateInfo? latestForChannel,
    required bool isUpdateAvailable,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: tonalBg, shape: BoxShape.circle),
            child: Icon(
              isUpdateAvailable
                  ? Icons.system_update_rounded
                  : Icons.history_rounded,
              size: 22,
              color: tonalFg,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      'Current Version',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: tonalBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        isRunningBeta ? 'Beta' : 'Stable',
                        style: TextStyle(
                          color: tonalFg,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _currentVersion,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    if (_isChecking) ...<Widget>[
                      SizedBox(
                        width: 13,
                        height: 13,
                        child: M3EProgressIndicator.circular(
                          strokeWidth: 2,
                          trackStrokeWidth: 2,
                          color: tonalFg,
                          trackColor: tonalFg.withValues(alpha: 0.22),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        _isChecking
                            ? 'Checking GitHub Releases...'
                            : latestForChannel != null
                            ? (isUpdateAvailable
                                  ? 'Update available: v${latestForChannel.version} (${latestForChannel.formattedFileSize})'
                                  : (isRunningBeta && !latestForChannel.isBeta
                                        ? 'Latest Stable: ${latestForChannel.version}'
                                        : 'Latest: ${latestForChannel.version}'))
                            : 'Release info unavailable',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isUpdateAvailable
                              ? tonalFg
                              : colorScheme.onSurfaceVariant,
                          fontWeight: isUpdateAvailable
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the actions card with muted tonal primary button and borderless secondary controls.
  Widget _buildActionsCard({
    required BuildContext context,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color cardBg,
    required Color tonalBg,
    required Color tonalFg,
    required Color subtleButtonBg,
    required Color accent,
    required bool isBetaChannel,
    required AppUpdateInfo? latestForChannel,
    required AppUpdateInfo? latestStable,
    required bool isUpdateAvailable,
    required bool canDowngrade,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_isDownloading) ...<Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  _isDowngradeDownload
                      ? 'Saving stable APK...'
                      : (_progress >= 1.0
                            ? 'Opening installer...'
                            : 'Downloading release...'),
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${(_progress * 100).toInt()}%',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tonalFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: _progress > 0 ? _progress : null,
                minHeight: 6,
                valueColor: AlwaysStoppedAnimation<Color>(accent),
                backgroundColor: accent.withValues(alpha: 0.16),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _totalBytes > 0
                  ? '${_formatMb(_downloadedBytes)} / ${_formatMb(_totalBytes)}'
                  : _formatMb(_downloadedBytes),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
          ],
          _buildPillActionButton(
            backgroundColor: tonalBg,
            foregroundColor: tonalFg,
            icon: _isChecking
                ? SizedBox(
                    width: 17,
                    height: 17,
                    child: M3EProgressIndicator.circular(
                      strokeWidth: 2,
                      trackStrokeWidth: 2,
                      color: tonalFg,
                      trackColor: tonalFg.withValues(alpha: 0.22),
                    ),
                  )
                : Icon(Icons.refresh_rounded, size: 19, color: tonalFg),
            label: _isChecking ? 'Checking...' : 'Check for Update',
            onTap: (_isChecking || _isDownloading)
                ? null
                : () {
                    M3EHaptics.trigger(M3EHapticFeedback.light);
                    _checkForUpdates(showFeedback: true);
                  },
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _buildPillActionButton(
                  backgroundColor: subtleButtonBg,
                  foregroundColor: colorScheme.onSurface,
                  icon: Icon(
                    Icons.history_rounded,
                    size: 18,
                    color: colorScheme.onSurface,
                  ),
                  label: 'Changelog',
                  onTap: latestForChannel == null
                      ? null
                      : () {
                          M3EHaptics.trigger(M3EHapticFeedback.light);
                          Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  ChangelogScreen(release: latestForChannel),
                            ),
                          );
                        },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildPillActionButton(
                  backgroundColor: isUpdateAvailable ? tonalBg : subtleButtonBg,
                  foregroundColor: isUpdateAvailable
                      ? tonalFg
                      : colorScheme.onSurface,
                  icon: Icon(
                    Icons.download_rounded,
                    size: 18,
                    color: isUpdateAvailable ? tonalFg : colorScheme.onSurface,
                  ),
                  label: isUpdateAvailable && latestForChannel != null
                      ? 'Update v${latestForChannel.version}'
                      : 'Download Latest',
                  onTap:
                      (_isDownloading ||
                          _isChecking ||
                          latestForChannel == null)
                      ? null
                      : () {
                          M3EHaptics.trigger(M3EHapticFeedback.medium);
                          _downloadLatestRelease(latestForChannel);
                        },
                ),
              ),
            ],
          ),
          if (isBetaChannel &&
              canDowngrade &&
              latestStable != null) ...<Widget>[
            const SizedBox(height: 10),
            _buildPillActionButton(
              backgroundColor: Colors.transparent,
              foregroundColor: colorScheme.onSurfaceVariant,
              icon: Icon(
                Icons.history_rounded,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
              label: 'Downgrade to Last Stable (v${latestStable.version})',
              onTap: (_isDownloading || _isChecking)
                  ? null
                  : () {
                      M3EHaptics.trigger(M3EHapticFeedback.light);
                      _promptAndDownloadStableDowngrade(latestStable);
                    },
            ),
          ],
        ],
      ),
    );
  }

  /// Builds a slim, calm pill button with zero hard borders.
  Widget _buildPillActionButton({
    required Color backgroundColor,
    required Color foregroundColor,
    required Widget icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    final disabled = onTap == null;
    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Opacity(
            opacity: disabled ? 0.45 : 1.0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                icon,
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foregroundColor,
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the preferences card with circular icons, divider, and 2-option Stable/Beta pill bar.
  Widget _buildPreferencesCard({
    required MusicPlayerController controller,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color cardBg,
    required Color tonalBg,
    required Color tonalFg,
    required Color subtleButtonBg,
    required Color accent,
    required bool isBetaChannel,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: tonalBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.notifications_active_outlined,
                  size: 20,
                  color: tonalFg,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Enable Update Notification',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isBetaChannel
                          ? 'Get notified when a new stable or beta version is released'
                          : 'Get notified when a new stable version is released',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: _notificationsEnabled,
                activeThumbColor: tonalFg,
                activeTrackColor: tonalBg,
                onChanged: (val) async {
                  M3EHaptics.trigger(M3EHapticFeedback.light);
                  setState(() => _notificationsEnabled = val);
                  await AppUpdateService.setUpdateNotificationEnabled(val);
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(
            height: 1,
            color: colorScheme.outlineVariant.withValues(alpha: 0.25),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: tonalBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.tune_rounded, size: 20, color: tonalFg),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          'Update Channel',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Choose between tested releases and early-access beta builds.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: subtleButtonBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _buildChannelSegment(
                    label: 'Stable',
                    selected: !isBetaChannel,
                    tonalBg: tonalBg,
                    tonalFg: tonalFg,
                    inactiveFg: colorScheme.onSurfaceVariant,
                    onTap: () => _handleChannelSelection(controller, false),
                  ),
                ),
                Expanded(
                  child: _buildChannelSegment(
                    label: 'Beta',
                    selected: isBetaChannel,
                    tonalBg: tonalBg,
                    tonalFg: tonalFg,
                    inactiveFg: colorScheme.onSurfaceVariant,
                    onTap: () => _handleChannelSelection(controller, true),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Builds an individual segment inside the borderless Stable/Beta pill selector.
  Widget _buildChannelSegment({
    required String label,
    required bool selected,
    required Color tonalBg,
    required Color tonalFg,
    required Color inactiveFg,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: 40,
        decoration: BoxDecoration(
          color: selected ? tonalBg : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: selected ? tonalFg : inactiveFg,
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
            ),
          ),
        ),
      ),
    );
  }
}
