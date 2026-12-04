import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/music_player_controller.dart';
import '../../../core/offline/download_notification_service.dart';
import '../../../core/update/app_update_screen.dart';
import '../../../core/update/app_update_service.dart';

/// M3E About page displaying app version, architecture, links, and lead developer details.
class AboutScreen extends StatefulWidget {
  /// Creates the About screen.
  const AboutScreen({super.key});

  /// Pushes the About screen onto the active navigator.
  static Future<void> show(BuildContext context) {
    return Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => const AboutScreen()));
  }

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _archLabel = Platform.operatingSystem.toUpperCase();

  @override
  void initState() {
    super.initState();
    _resolveArchLabel();
  }

  Future<void> _resolveArchLabel() async {
    try {
      if (Platform.isAndroid) {
        final AndroidDeviceInfo info = await DeviceInfoPlugin().androidInfo;
        final String primaryAbi = info.supportedAbis.isNotEmpty
            ? info.supportedAbis.first.toLowerCase()
            : '';
        String label = 'ANDROID';
        if (primaryAbi.contains('arm64')) {
          label = 'ARM64';
        } else if (primaryAbi.contains('armeabi')) {
          label = 'ARM32';
        } else if (primaryAbi.contains('x86_64')) {
          label = 'x86_64';
        }
        if (mounted) {
          setState(() => _archLabel = label);
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = context.watch<MusicPlayerController>();
    final bool isDark = theme.brightness == Brightness.dark;
    final Color accent = controller.getLegibleAccentColor(isDark);

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            M3EHaptics.trigger(M3EHapticFeedback.light);
            Navigator.of(context).pop();
          },
        ),
        title: const Text(
          'About',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 20),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          child: Column(
            children: <Widget>[
              const SizedBox(height: 8),
              SizedBox(
                width: 132,
                height: 132,
                child: ClipOval(
                  child: Image.asset(
                    'assets/images/google_music_logo.png',
                    width: 132,
                    height: 132,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              Text(
                'Google Music',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  _VersionPill(
                    label: 'v${AppUpdateService.currentAppVersion}',
                    accent: accent,
                  ),
                  const SizedBox(width: 8),
                  _VersionPill(label: _archLabel, accent: accent),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  _QuickIconButton(
                    icon: Icons.code_rounded,
                    tooltip: 'GitHub Repository',
                    color: colorScheme.onSurface,
                    onTap: () => DownloadNotificationService.openUrl(
                      'https://github.com/Manikants98/google_music',
                    ),
                  ),
                  const SizedBox(width: 14),
                  _QuickIconButton(
                    icon: Icons.language_rounded,
                    tooltip: 'Website',
                    color: colorScheme.onSurface,
                    onTap: () => DownloadNotificationService.openUrl(
                      'https://mkx.monster/',
                    ),
                  ),
                  const SizedBox(width: 14),
                  _QuickIconButton(
                    icon: Icons.send_rounded,
                    tooltip: 'Report an Issue',
                    color: colorScheme.onSurface,
                    onTap: () => DownloadNotificationService.openUrl(
                      'https://github.com/Manikants98/google_music/issues',
                    ),
                  ),
                  const SizedBox(width: 14),
                  _QuickIconButton(
                    icon: Icons.system_update_rounded,
                    tooltip: 'Updates',
                    color: colorScheme.onSurface,
                    onTap: () => AppUpdateScreen.show(context),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              M3EButtonGroup(
                type: M3EButtonGroupType.connected,
                style: M3EButtonStyle.tonal,
                size: M3EButtonSize.sm,
                spacing: 5,
                haptic: M3EHapticFeedback.light,
                onSelectedIndexChanged: (int? index) {
                  if (index == 0) {
                    DownloadNotificationService.openUrl(
                      'https://github.com/Manikants98/google_music',
                    );
                  } else if (index == 1) {
                    AppUpdateScreen.show(context);
                  }
                },
                actions: const <M3EButtonGroupAction>[
                  M3EButtonGroupAction(
                    icon: Icon(Icons.code_rounded, size: 18),
                    label: Text('GitHub Repo'),
                  ),
                  M3EButtonGroupAction(
                    icon: Icon(Icons.system_update_rounded, size: 18),
                    label: Text('Check for Updates'),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Row(
                children: <Widget>[
                  Text(
                    'Lead Developer',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Divider(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                      thickness: 1,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  children: <Widget>[
                    Container(
                      width: 88,
                      height: 88,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: accent.withValues(alpha: 0.75),
                          width: 1.5,
                        ),
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/images/lead_developer.jpg',
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Mani Kant Sharma',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Flutter • React • Node',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        _CircleOutlinedButton(
                          icon: Icons.code_rounded,
                          tooltip: 'GitHub',
                          color: colorScheme.onSurface,
                          borderColor: colorScheme.outlineVariant,
                          onTap: () => DownloadNotificationService.openUrl(
                            'https://github.com/Manikants98',
                          ),
                        ),
                        const SizedBox(width: 14),
                        _CircleOutlinedButton(
                          icon: Icons.language_rounded,
                          tooltip: 'Website',
                          color: colorScheme.onSurface,
                          borderColor: colorScheme.outlineVariant,
                          onTap: () => DownloadNotificationService.openUrl(
                            'https://mkx.monster/',
                          ),
                        ),
                        const SizedBox(width: 14),
                        _CircleOutlinedButton(
                          icon: Icons.alternate_email_rounded,
                          tooltip: 'Email',
                          color: colorScheme.onSurface,
                          borderColor: colorScheme.outlineVariant,
                          onTap: () => DownloadNotificationService.openUrl(
                            'mailto:manikantsharmaaa@gmail.com',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Outlined pill badge showing version or architecture metadata.
class _VersionPill extends StatelessWidget {
  final String label;
  final Color accent;

  const _VersionPill({required this.label, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.4), width: 1.2),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: accent,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Compact icon button used in the quick-links row.
class _QuickIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  const _QuickIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, color: color, size: 22),
      onPressed: () {
        M3EHaptics.trigger(M3EHapticFeedback.light);
        onTap();
      },
    );
  }
}

/// Circular outlined icon button inside the Lead Developer card.
class _CircleOutlinedButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final Color borderColor;
  final VoidCallback onTap;

  const _CircleOutlinedButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () {
          M3EHaptics.trigger(M3EHapticFeedback.light);
          onTap();
        },
        borderRadius: BorderRadius.circular(100),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: borderColor.withValues(alpha: 0.7)),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: color, size: 18),
        ),
      ),
    );
  }
}
