import 'dart:async';

import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../audio/music_player_controller.dart';
import '../widgets/m3e_widgets.dart';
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

  /// Shows the release-channel disclosure dialog and returns true if confirmed.
  Future<bool> _showChannelDisclosureDialog({
    required String title,
    required String confirmLabel,
  }) async {
    final controller = context.read<MusicPlayerController>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colorScheme = theme.colorScheme;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 24,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(title),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.45,
            ),
            child: SizedBox(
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
              label: Text(confirmLabel),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        );
      },
    );
    return confirmed == true;
  }

  /// Toggles update notifications, confirming with channel details when enabling.
  Future<void> _handleNotificationsToggle(bool enable) async {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    if (enable) {
      final confirmed = await _showChannelDisclosureDialog(
        title: 'Update Notification',
        confirmLabel: 'Enable',
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _notificationsEnabled = enable);
    await AppUpdateService.setUpdateNotificationEnabled(enable);
  }

  /// Confirms switching to the Beta channel with an explanation of both channels.
  Future<void> _handleChannelSelection(
    MusicPlayerController controller,
    bool enableBeta,
  ) async {
    if (controller.isBetaChannelEnabled == enableBeta) return;
    M3EHaptics.trigger(M3EHapticFeedback.light);

    if (enableBeta) {
      final confirmed = await _showChannelDisclosureDialog(
        title: 'Beta Updates',
        confirmLabel: 'Enable',
      );
      if (!confirmed || !mounted) return;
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
    final isUpdateAvailable = overview?.isUpdateAvailable ?? false;

    return Scaffold(
      backgroundColor: colorScheme.surface.withValues(alpha: 1.0),
      appBar: AppBar(
        backgroundColor: colorScheme.surface.withValues(alpha: 1.0),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        title: Text(
          'Updates',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 40),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              isBetaChannel
                  ? 'Beta & stable releases and release notes'
                  : 'Stable releases and release notes',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 10),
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
          const SizedBox(height: 5),
          _buildActionsCard(
            context: context,
            theme: theme,
            colorScheme: colorScheme,
            cardBg: cardBg,
            tonalBg: tonalBg,
            tonalFg: tonalFg,
            subtleButtonBg: subtleButtonBg,
            accent: accent,
            latestForChannel: latestForChannel,
            isUpdateAvailable: isUpdateAvailable,
          ),
          Center(
            child: Text(
              'Last checked: ${_formatLastChecked(_lastCheckedAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (_statusError != null) ...<Widget>[
            const SizedBox(height: 10),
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
          const SizedBox(height: 10),
          _buildPreferencesCard(
            controller: controller,
            theme: theme,
            colorScheme: colorScheme,
            cardBg: cardBg,
            tonalBg: tonalBg,
            tonalFg: tonalFg,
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
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          M3ETonalIcon(
            icon: isUpdateAvailable
                ? Icons.system_update_rounded
                : Icons.history_rounded,
            size: 44,
            iconSize: 22,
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
                        borderRadius: BorderRadius.circular(6),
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
                    Expanded(
                      child: Text(
                        latestForChannel != null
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
    required AppUpdateInfo? latestForChannel,
    required bool isUpdateAvailable,
  }) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_isDownloading) ...<Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  _progress >= 1.0
                      ? 'Opening installer...'
                      : 'Downloading release...',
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
            M3EProgressIndicator.linear(
              value: _progress > 0 ? _progress : null,
              linearSize: M3EProgressIndicatorSize.s,
              color: tonalFg,
              trackColor: tonalBg,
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
            size: M3EButtonSize.md,
            icon: (_isChecking || _isDownloading)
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
                : Icon(
                    isUpdateAvailable && latestForChannel != null
                        ? Icons.system_update_rounded
                        : Icons.refresh_rounded,
                    size: 19,
                    color: tonalFg,
                  ),
            label: _isDownloading
                ? 'Downloading...'
                : _isChecking
                ? 'Checking...'
                : (isUpdateAvailable && latestForChannel != null
                      ? 'Update to v${latestForChannel.version}'
                      : 'Check for Update'),
            onTap: (_isChecking || _isDownloading)
                ? null
                : () {
                    M3EHaptics.trigger(M3EHapticFeedback.light);
                    if (isUpdateAvailable && latestForChannel != null) {
                      _downloadLatestRelease(latestForChannel);
                    } else {
                      _checkForUpdates(showFeedback: true);
                    }
                  },
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: _buildConnectedSegmentButton(
                  height: 40,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(20),
                    right: Radius.circular(6),
                  ),
                  backgroundColor: subtleButtonBg,
                  foregroundColor: colorScheme.onSurface,
                  icon: Icons.history_rounded,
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
              const SizedBox(width: 5),
              Expanded(
                flex: 3,
                child: _buildConnectedSegmentButton(
                  height: 40,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(6),
                    right: Radius.circular(20),
                  ),
                  backgroundColor: subtleButtonBg,
                  foregroundColor: colorScheme.onSurface,
                  icon: Icons.download_rounded,
                  label: 'Get Latest Update',
                  onTap:
                      (!_isDownloading &&
                          !_isChecking &&
                          latestForChannel != null)
                      ? () {
                          M3EHaptics.trigger(M3EHapticFeedback.light);
                          _downloadLatestRelease(latestForChannel);
                        }
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Builds a connected-segment pill button with custom asymmetric corner radii.
  Widget _buildConnectedSegmentButton({
    required double height,
    required BorderRadius borderRadius,
    required Color backgroundColor,
    required Color foregroundColor,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    return SizedBox(
      height: height,
      child: Material(
        color: backgroundColor,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 18, color: foregroundColor),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foregroundColor,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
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

  /// Builds a slim, calm M3EButton pill with muted tonal colors and zero borders.
  Widget _buildPillActionButton({
    required Color backgroundColor,
    required Color foregroundColor,
    required Widget icon,
    required String label,
    required VoidCallback? onTap,
    required M3EButtonSize size,
  }) {
    return M3EButton(
      decoration: M3EButtonDecoration(
        haptic: M3EHapticFeedback.light,
        backgroundColor: WidgetStateProperty.all(backgroundColor),
        foregroundColor: WidgetStateProperty.all(foregroundColor),
      ),
      shape: M3EButtonShape.round,
      style: M3EButtonStyle.filled,
      size: size,
      icon: icon,
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      onPressed: onTap,
    );
  }

  /// Builds the preferences section using M3EList with circular icons and toggles.
  Widget _buildPreferencesCard({
    required MusicPlayerController controller,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color cardBg,
    required Color tonalBg,
    required Color tonalFg,
    required Color accent,
    required bool isBetaChannel,
  }) {
    return M3EList(
      color: cardBg,
      outerRadius: 12,
      innerRadius: 6,
      gap: 3,
      haptic: M3EHapticFeedback.light,
      itemCount: 2,
      itemBuilder: (BuildContext context, int index) {
        final isNotif = index == 0;
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              M3ETonalIcon(
                icon: isNotif
                    ? Icons.notifications_active_outlined
                    : Icons.tune_rounded,
                size: 44,
                iconSize: 20,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      isNotif
                          ? 'Enable Update Notification'
                          : 'Receive Beta Updates',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isNotif
                          ? (isBetaChannel
                                ? 'Get notified when a new stable or beta version is released'
                                : 'Get notified when a new stable version is released')
                          : (isBetaChannel
                                ? 'Receiving early-access beta and stable releases'
                                : 'Get early access to upcoming features and fixes'),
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
                value: isNotif ? _notificationsEnabled : isBetaChannel,
                activeThumbColor: tonalFg,
                activeTrackColor: tonalBg,
                onChanged: isNotif
                    ? _handleNotificationsToggle
                    : (val) => _handleChannelSelection(controller, val),
              ),
            ],
          ),
        );
      },
    );
  }
}
