import 'dart:async';

import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../features/settings/presentation/youtube_signin_screen.dart';
import '../../main.dart';
import '../audio/music_player_controller.dart';
import '../offline/download_notification_service.dart';
import '../sync/cloud_sync_service.dart';
import '../widgets/m3e_widgets.dart';
import 'google_auth_service.dart';

/// Top-bar circular Google account avatar button matching Google apps.
class GoogleAccountAvatarButton extends StatelessWidget {
  /// Creates an account avatar button.
  const GoogleAccountAvatarButton({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<GoogleAuthService>();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final user = auth.currentUser;

    final String initials = _buildInitials(user?.displayName ?? user?.email);

    return IconButton(
      tooltip: user != null
          ? 'Google Account (${user.email})'
          : 'Sign in with Google',
      onPressed: () {
        M3EHaptics.trigger(M3EHapticFeedback.light);
        GoogleAccountDialog.show(context);
      },
      icon: SizedBox(
        width: 32,
        height: 32,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: user == null
              ? Container(
                  color: colorScheme.surfaceContainerHigh,
                  child: Icon(
                    Icons.person_outline_rounded,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                )
              : (user.photoUrl != null && user.photoUrl!.isNotEmpty)
              ? Image.network(
                  user.photoUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => _InitialsAvatar(
                    initials: initials,
                    backgroundColor: colorScheme.primaryContainer,
                    textColor: colorScheme.onPrimaryContainer,
                    fontSize: 12,
                  ),
                )
              : _InitialsAvatar(
                  initials: initials,
                  backgroundColor: colorScheme.primaryContainer,
                  textColor: colorScheme.onPrimaryContainer,
                  fontSize: 12,
                ),
        ),
      ),
    );
  }

  /// Extracts up to two uppercase initials from a display name or email.
  static String _buildInitials(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'G';
    final parts = raw
        .trim()
        .split(RegExp(r'\s+'))
        .where((String p) => p.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return parts.first
        .substring(0, parts.first.length >= 2 ? 2 : 1)
        .toUpperCase();
  }
}

/// Option descriptor for rows inside the collapsible Switch account [M3EList].
class _AccountOption {
  final IconData icon;
  final String title;
  final String? subtitle;
  final GoogleUserProfile? accountProfile;
  final Color iconColor;
  final VoidCallback? onTap;

  const _AccountOption({
    required this.icon,
    required this.title,
    this.subtitle,
    this.accountProfile,
    required this.iconColor,
    required this.onTap,
  });
}

/// Gmail-style full-screen Google Account management page built with M3E components.
class GoogleAccountDialog extends StatefulWidget {
  /// Creates the Google Account page.
  const GoogleAccountDialog({super.key});

  /// Opens the full-screen Google Account modal page over the active context.
  static Future<void> show(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => const GoogleAccountDialog(),
      ),
    );
  }

  @override
  State<GoogleAccountDialog> createState() => _GoogleAccountDialogState();
}

class _GoogleAccountDialogState extends State<GoogleAccountDialog> {
  bool _switchAccountExpanded = true;
  String? _switchingAccountId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final auth = context.watch<GoogleAuthService>();
    final controller = context.watch<MusicPlayerController>();
    final accent = controller.getLegibleAccentColor(
      theme.brightness == Brightness.dark,
    );
    final user = auth.currentUser;
    final displayName =
        (user?.displayName != null && user!.displayName!.trim().isNotEmpty)
        ? user.displayName!.trim()
        : 'there';
    const int oneGbBytes = 1024 * 1024 * 1024;
    final int usedBytes = controller.offlineService.totalBytesUsed;
    final int usedPercent = ((usedBytes / oneGbBytes) * 100).round().clamp(
      0,
      100,
    );
    final double offlineRatio = (usedBytes / oneGbBytes).clamp(0.015, 1.0);

    final bool isBusy = auth.isBusy || _switchingAccountId != null;

    final List<_AccountOption> accountOptions = <_AccountOption>[
      for (final GoogleUserProfile saved in auth.otherAccounts)
        _AccountOption(
          icon: Icons.account_circle_outlined,
          title:
              (saved.displayName != null &&
                  saved.displayName!.trim().isNotEmpty)
              ? saved.displayName!.trim()
              : saved.email,
          subtitle: _switchingAccountId == saved.id
              ? 'Switching account...'
              : saved.email,
          accountProfile: saved,
          iconColor: accent,
          onTap: isBusy
              ? null
              : () async {
                  setState(() => _switchingAccountId = saved.id);
                  try {
                    await Future.wait(<Future<void>>[
                      CloudSyncService.instance.handleAccountSwitch(
                        controller,
                        GoogleAuthService.storageKeyForProfile(saved),
                      ),
                      Future<void>.delayed(const Duration(milliseconds: 550)),
                    ]);
                    await auth.switchToSavedAccount(saved);
                    if (mounted) {
                      _resetAppToRoot(saved.id);
                    }
                  } finally {
                    if (mounted) {
                      setState(() => _switchingAccountId = null);
                    }
                  }
                },
        ),
      _AccountOption(
        icon: Icons.add_rounded,
        title: 'Add another account',
        iconColor: accent,
        onTap: isBusy
            ? null
            : () async {
                CloudSyncService.instance.cancelPendingBackup();
                final bool signedIn = await auth.signIn();
                if (signedIn) {
                  await controller.switchAccountStorage(
                    auth.activeStorageKey,
                    mergeGuestData: user == null,
                  );
                  await CloudSyncService.instance.syncNow(controller);
                  if (mounted) {
                    await YouTubeSignInScreen.ensureConnected(
                      this.context,
                      emailHint: auth.currentUser?.email,
                    );
                  }
                  if (mounted) {
                    _resetAppToRoot(auth.currentUser?.id ?? 'signed_in');
                  }
                }
              },
      ),
      if (user != null) ...<_AccountOption>[
        _AccountOption(
          icon: Icons.manage_accounts_outlined,
          title: 'Manage Google Account',
          iconColor: colorScheme.onSurface,
          onTap: () => DownloadNotificationService.openUrl(
            'https://myaccount.google.com',
          ),
        ),
        _AccountOption(
          icon: Icons.logout_rounded,
          title: 'Sign out',
          iconColor: colorScheme.onSurface,
          onTap: isBusy
              ? null
              : () async {
                  CloudSyncService.instance.cancelPendingBackup();
                  await auth.signOut();
                  await controller.switchAccountStorage(auth.activeStorageKey);
                  if (mounted) {
                    _resetAppToRoot(
                      'signed_out_${DateTime.now().millisecondsSinceEpoch}',
                    );
                  }
                },
        ),
      ],
    ];

    return Scaffold(
      backgroundColor: colorScheme.surface.withValues(alpha: 1.0),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 28,
                ),
                child: IntrinsicHeight(
                  child: Column(
                    children: <Widget>[
                      SizedBox(
                        height: 44,
                        child: Stack(
                          alignment: Alignment.center,
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 48,
                              ),
                              child: Text(
                                user?.email ?? 'Google Music Account',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: M3EIconButton(
                                variant: M3EIconButtonVariant.standard,
                                size: M3EIconButtonSize.sm,
                                haptic: M3EHapticFeedback.light,
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      GestureDetector(
                        onTap: user == null
                            ? null
                            : () {
                                M3EHaptics.trigger(M3EHapticFeedback.light);
                                DownloadNotificationService.openUrl(
                                  'https://myaccount.google.com/personal-info',
                                );
                              },
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            SizedBox(
                              width: 86,
                              height: 86,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(24),
                                child: user == null
                                    ? Container(
                                        color:
                                            colorScheme.surfaceContainerHighest,
                                        child: Icon(
                                          Icons.person_rounded,
                                          size: 42,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                      )
                                    : (user.photoUrl != null &&
                                          user.photoUrl!.isNotEmpty)
                                    ? Image.network(
                                        user.photoUrl!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => _InitialsAvatar(
                                          initials:
                                              GoogleAccountAvatarButton._buildInitials(
                                                user.displayName ?? user.email,
                                              ),
                                          backgroundColor:
                                              colorScheme.primaryContainer,
                                          textColor:
                                              colorScheme.onPrimaryContainer,
                                          fontSize: 28,
                                        ),
                                      )
                                    : _InitialsAvatar(
                                        initials:
                                            GoogleAccountAvatarButton._buildInitials(
                                              user.displayName ?? user.email,
                                            ),
                                        backgroundColor:
                                            colorScheme.primaryContainer,
                                        textColor:
                                            colorScheme.onPrimaryContainer,
                                        fontSize: 28,
                                      ),
                              ),
                            ),
                            if (user != null)
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerHighest,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: colorScheme.surfaceContainerLow,
                                      width: 2,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.photo_camera_outlined,
                                    size: 15,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        user != null
                            ? 'Hi, $displayName!'
                            : 'Sign in with your Google Account',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (user != null)
                        M3EButton(
                          decoration: const M3EButtonDecoration(
                            haptic: M3EHapticFeedback.light,
                          ),

                          label: const Text('Manage your Google Account'),
                          style: M3EButtonStyle.outlined,
                          size: M3EButtonSize.sm,
                          onPressed: () {
                            DownloadNotificationService.openUrl(
                              'https://myaccount.google.com',
                            );
                          },
                        )
                      else
                        M3EButton(
                          decoration: const M3EButtonDecoration(
                            haptic: M3EHapticFeedback.light,
                          ),
                          icon: auth.isBusy
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: M3EProgressIndicator.circular(
                                    strokeWidth: 2,
                                    trackStrokeWidth: 2,
                                    color: colorScheme.onPrimary,
                                    trackColor: colorScheme.onPrimary
                                        .withValues(alpha: 0.25),
                                  ),
                                )
                              : const Icon(Icons.login_rounded, size: 18),
                          label: Text(
                            auth.isBusy
                                ? 'Signing in...'
                                : 'Sign in with Google',
                          ),
                          style: M3EButtonStyle.filled,
                          size: M3EButtonSize.md,
                          onPressed: auth.isBusy
                              ? null
                              : () async {
                                  CloudSyncService.instance
                                      .cancelPendingBackup();
                                  final bool signedIn = await auth.signIn();
                                  if (signedIn) {
                                    await controller.switchAccountStorage(
                                      auth.activeStorageKey,
                                      mergeGuestData: true,
                                    );
                                    await CloudSyncService.instance.syncNow(
                                      controller,
                                    );
                                    if (mounted) {
                                      await YouTubeSignInScreen.ensureConnected(
                                        this.context,
                                        emailHint: auth.currentUser?.email,
                                      );
                                    }
                                    if (mounted) {
                                      _resetAppToRoot(
                                        auth.currentUser?.id ?? 'signed_in',
                                      );
                                    }
                                  }
                                },
                        ),
                      const SizedBox(height: 22),
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Column(
                          children: <Widget>[
                            Material(
                              color: colorScheme.surfaceContainer,
                              borderRadius: BorderRadius.vertical(
                                top: const Radius.circular(24),
                                bottom: Radius.circular(
                                  _switchAccountExpanded ? 4 : 24,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () {
                                  M3EHaptics.trigger(M3EHapticFeedback.light);
                                  setState(() {
                                    _switchAccountExpanded =
                                        !_switchAccountExpanded;
                                  });
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 15,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          'Switch account',
                                          style: theme.textTheme.bodyLarge
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 15,
                                              ),
                                        ),
                                      ),
                                      Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: colorScheme
                                              .surfaceContainerHighest,
                                          shape: BoxShape.circle,
                                        ),
                                        child: AnimatedRotation(
                                          turns: _switchAccountExpanded
                                              ? 0.0
                                              : 0.5,
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          child: Icon(
                                            Icons.keyboard_arrow_up_rounded,
                                            size: 20,
                                            color: colorScheme.onSurface,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            AnimatedSize(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                              child: _switchAccountExpanded
                                  ? Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: M3EList(
                                        color: colorScheme.surfaceContainer,
                                        outerRadius: 24,
                                        innerRadius: 4,
                                        gap: 2,
                                        borderRadiusBuilder:
                                            (int index, M3ECardPosition _) {
                                              final bool isLast =
                                                  index ==
                                                  accountOptions.length - 1;
                                              return BorderRadius.vertical(
                                                top: const Radius.circular(4),
                                                bottom: Radius.circular(
                                                  isLast ? 24 : 4,
                                                ),
                                              );
                                            },
                                        haptic: M3EHapticFeedback.light,
                                        itemCount: accountOptions.length,
                                        onTap: (int index) =>
                                            accountOptions[index].onTap?.call(),
                                        itemBuilder: (BuildContext context, int index) {
                                          final option = accountOptions[index];
                                          return Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 12,
                                            ),
                                            child: Row(
                                              children: <Widget>[
                                                if (option.accountProfile !=
                                                    null)
                                                  ClipOval(
                                                    child: SizedBox(
                                                      width: 32,
                                                      height: 32,
                                                      child:
                                                          (option
                                                                      .accountProfile!
                                                                      .photoUrl !=
                                                                  null &&
                                                              option
                                                                  .accountProfile!
                                                                  .photoUrl!
                                                                  .isNotEmpty)
                                                          ? Image.network(
                                                              option
                                                                  .accountProfile!
                                                                  .photoUrl!,
                                                              fit: BoxFit.cover,
                                                              errorBuilder: (_, _, _) => _InitialsAvatar(
                                                                initials: GoogleAccountAvatarButton._buildInitials(
                                                                  option
                                                                          .accountProfile!
                                                                          .displayName ??
                                                                      option
                                                                          .accountProfile!
                                                                          .email,
                                                                ),
                                                                backgroundColor:
                                                                    colorScheme
                                                                        .primaryContainer,
                                                                textColor:
                                                                    colorScheme
                                                                        .onPrimaryContainer,
                                                                fontSize: 12,
                                                              ),
                                                            )
                                                          : _InitialsAvatar(
                                                              initials: GoogleAccountAvatarButton._buildInitials(
                                                                option
                                                                        .accountProfile!
                                                                        .displayName ??
                                                                    option
                                                                        .accountProfile!
                                                                        .email,
                                                              ),
                                                              backgroundColor:
                                                                  colorScheme
                                                                      .primaryContainer,
                                                              textColor: colorScheme
                                                                  .onPrimaryContainer,
                                                              fontSize: 12,
                                                            ),
                                                    ),
                                                  )
                                                else
                                                  M3ETonalIcon(
                                                    icon: option.icon,
                                                    iconColor: option.iconColor,
                                                    backgroundColor: option
                                                        .iconColor
                                                        .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                    size: 32,
                                                    iconSize: 18,
                                                  ),
                                                const SizedBox(width: 14),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: <Widget>[
                                                      Text(
                                                        option.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w500,
                                                          fontSize: 15,
                                                        ),
                                                      ),
                                                      if (option.subtitle !=
                                                          null)
                                                        Text(
                                                          option.subtitle!,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: theme
                                                              .textTheme
                                                              .bodySmall
                                                              ?.copyWith(
                                                                color: colorScheme
                                                                    .onSurfaceVariant,
                                                              ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                                if (option.accountProfile !=
                                                        null &&
                                                    _switchingAccountId ==
                                                        option
                                                            .accountProfile!
                                                            .id) ...<Widget>[
                                                  const SizedBox(width: 12),
                                                  SizedBox(
                                                    width: 18,
                                                    height: 18,
                                                    child:
                                                        M3EProgressIndicator.circular(
                                                          strokeWidth: 2.2,
                                                          trackStrokeWidth: 2.2,
                                                          color: accent,
                                                          trackColor: accent
                                                              .withValues(
                                                                alpha: 0.22,
                                                              ),
                                                        ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                M3ETonalIcon(
                                  icon: Icons.cloud_done_outlined,
                                  iconColor: accent,
                                  backgroundColor: accent.withValues(
                                    alpha: 0.14,
                                  ),
                                  size: 34,
                                  iconSize: 18,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    '$usedPercent% of 1 GB used',
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            M3EProgressIndicator.linear(
                              value: offlineRatio,
                              linearSize: M3EProgressIndicatorSize.s,
                              color: accent,
                              trackColor: colorScheme.surfaceContainerHighest,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${controller.offlineService.formattedStorageUsed} of 1 GB',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: 24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          M3EButton(
                            decoration: const M3EButtonDecoration(
                              haptic: M3EHapticFeedback.light,
                            ),
                            label: Text(
                              'Privacy Policy',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            style: M3EButtonStyle.text,
                            size: M3EButtonSize.xs,
                            onPressed: () =>
                                DownloadNotificationService.openUrl(
                                  'https://policies.google.com/privacy',
                                ),
                          ),
                          Text(
                            '•',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          M3EButton(
                            decoration: const M3EButtonDecoration(
                              haptic: M3EHapticFeedback.light,
                            ),
                            label: Text(
                              'Terms of Service',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            style: M3EButtonStyle.text,
                            size: M3EButtonSize.xs,
                            onPressed: () =>
                                DownloadNotificationService.openUrl(
                                  'https://policies.google.com/terms',
                                ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Clears all pushed pages and rebuilds [MainNavigationShell] for [accountKey].
  void _resetAppToRoot(String accountKey) {
    PaintingBinding.instance.imageCache.clear();
    final NavigatorState? navigator =
        rootNavigatorKey.currentState ?? Navigator.maybeOf(context);
    navigator?.pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => MainNavigationShell(key: ValueKey<String>(accountKey)),
      ),
      (Route<dynamic> route) => false,
    );
  }
}

/// Circular fallback avatar rendering user initials.
class _InitialsAvatar extends StatelessWidget {
  final String initials;
  final Color backgroundColor;
  final Color textColor;
  final double fontSize;

  const _InitialsAvatar({
    required this.initials,
    required this.backgroundColor,
    required this.textColor,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: backgroundColor,
      alignment: Alignment.center,
      child: Text(
        initials,
        style: TextStyle(
          color: textColor,
          fontWeight: FontWeight.w800,
          fontSize: fontSize,
        ),
      ),
    );
  }
}
