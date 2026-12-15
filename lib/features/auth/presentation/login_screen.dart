import 'dart:async';

import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/music_player_controller.dart';
import '../../../core/auth/google_auth_service.dart';
import '../../../core/sync/cloud_sync_service.dart';

/// Mandatory Material 3 Expressive sign-in gate before entering Google Music.
class LoginScreen extends StatelessWidget {
  /// Creates a [LoginScreen].
  const LoginScreen({super.key});

  Future<void> _handleSignIn(
    BuildContext context, {
    GoogleUserProfile? savedProfile,
  }) async {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    final GoogleAuthService auth = GoogleAuthService.instance;
    final MusicPlayerController controller = context
        .read<MusicPlayerController>();

    bool success = false;
    if (savedProfile != null) {
      await auth.switchToSavedAccount(savedProfile);
      success = auth.isSignedIn;
    } else {
      success = await auth.signIn();
    }

    if (!success) return;
    await controller.switchAccountStorage(
      auth.activeStorageKey,
      mergeGuestData: true,
    );
    unawaited(CloudSyncService.instance.syncNow(controller));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final GoogleAuthService auth = context.watch<GoogleAuthService>();
    final List<GoogleUserProfile> savedAccounts = auth.knownAccounts;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(28),
                    ),
                    padding: const EdgeInsets.all(18),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(
                        'assets/icons/dark/google_music_dark_square_1024x1024.png',
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.music_note_rounded,
                          size: 46,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    'Welcome to Google Music',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Sign in with your Google account to stream music, sync playlists, and save your library.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 32),
                  if (savedAccounts.isNotEmpty) ...<Widget>[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Saved Accounts',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    M3EList(
                      color: colorScheme.surfaceContainerLow,
                      outerRadius: 18,
                      innerRadius: 4,
                      gap: 2,
                      itemCount: savedAccounts.length,
                      onTap: auth.isBusy
                          ? null
                          : (int index) => _handleSignIn(
                              context,
                              savedProfile: savedAccounts[index],
                            ),
                      itemBuilder: (BuildContext context, int index) {
                        final GoogleUserProfile account = savedAccounts[index];
                        final String label =
                            (account.displayName?.isNotEmpty ?? false)
                            ? account.displayName!
                            : account.email;
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: <Widget>[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: 40,
                                  height: 40,
                                  child:
                                      (account.photoUrl?.isNotEmpty ?? false)
                                      ? Image.network(
                                          account.photoUrl!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) =>
                                              _FallbackAvatar(
                                                label: label,
                                                colorScheme: colorScheme,
                                              ),
                                        )
                                      : _FallbackAvatar(
                                          label: label,
                                          colorScheme: colorScheme,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                    ),
                                    Text(
                                      account.email,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color:
                                                colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.arrow_forward_ios_rounded,
                                size: 15,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: M3EButton(
                      style: M3EButtonStyle.filled,
                      shape: M3EButtonShape.round,
                      size: M3EButtonSize.md,
                      onPressed: auth.isBusy
                          ? null
                          : () => _handleSignIn(context),
                      child: auth.isBusy
                          ? SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                const Icon(Icons.login_rounded, size: 20),
                                const SizedBox(width: 10),
                                Text(
                                  savedAccounts.isNotEmpty
                                      ? 'Use another Google account'
                                      : 'Continue with Google',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  if (auth.lastError != null &&
                      auth.lastError!.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        auth.lastError!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colorScheme.onErrorContainer,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FallbackAvatar extends StatelessWidget {
  final String label;
  final ColorScheme colorScheme;

  const _FallbackAvatar({required this.label, required this.colorScheme});

  @override
  Widget build(BuildContext context) {
    final String initial = label.trim().isNotEmpty
        ? label.trim()[0].toUpperCase()
        : 'G';
    return Container(
      color: colorScheme.primaryContainer,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: colorScheme.onPrimaryContainer,
          fontWeight: FontWeight.w800,
          fontSize: 16,
        ),
      ),
    );
  }
}
