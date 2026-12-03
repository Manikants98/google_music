import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../audio/music_player_controller.dart';
import 'app_update_info.dart';
import 'app_update_screen.dart';
import 'app_update_service.dart';

/// Modal dialog notifying the user about an available update and routing to [AppUpdateScreen].
class AppUpdateDialog extends StatelessWidget {
  /// Information container for the available update.
  final AppUpdateInfo updateInfo;

  /// Creates an application update info dialog.
  const AppUpdateDialog({super.key, required this.updateInfo});

  /// Displays the update info dialog over the active navigation context.
  static Future<void> show(BuildContext context, AppUpdateInfo updateInfo) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AppUpdateDialog(updateInfo: updateInfo),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = context.watch<MusicPlayerController>();
    final accent = controller.getLegibleAccentColor(
      theme.brightness == Brightness.dark,
    );

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentPadding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
      actionsPadding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
      titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
      title: Row(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.system_update_rounded, color: accent, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Update Available',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'v${updateInfo.version}',
                        style: TextStyle(
                          color: accent,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                    if (updateInfo.isBeta) ...<Widget>[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'BETA',
                          style: TextStyle(
                            color: Colors.amber,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Text(
                      updateInfo.formattedFileSize,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SizedBox(height: 8),
            Text(
              updateInfo.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.1,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SingleChildScrollView(
                child: _buildChangelogContent(
                  rawChangelog: updateInfo.changelog,
                  theme: theme,
                  colorScheme: colorScheme,
                  accent: accent,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        M3EButton(
          decoration: const M3EButtonDecoration(
            haptic: M3EHapticFeedback.light,
          ),
          label: Text(
            'Later',
            style: TextStyle(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          style: M3EButtonStyle.text,
          size: M3EButtonSize.sm,
          onPressed: () {
            AppUpdateService.dismissVersion(updateInfo.version);
            Navigator.of(context).pop();
          },
        ),
        const SizedBox(width: 8),
        M3EButton(
          decoration: const M3EButtonDecoration(
            haptic: M3EHapticFeedback.light,
          ),
          icon: const Icon(Icons.system_update_rounded, size: 18),
          label: const Text('Update Now'),
          style: M3EButtonStyle.filled,
          size: M3EButtonSize.sm,
          onPressed: () {
            final navigator = Navigator.of(context);
            navigator.pop();
            AppUpdateScreen.show(navigator.context);
          },
        ),
      ],
    );
  }

  /// Formats raw markdown changelog into styled headings and bullet points.
  Widget _buildChangelogContent({
    required String rawChangelog,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color accent,
  }) {
    if (rawChangelog.trim().isEmpty) {
      return Text(
        'Bug fixes and performance enhancements.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
          height: 1.4,
        ),
      );
    }

    final lines = rawChangelog.split(RegExp(r'\r?\n'));
    final widgets = <Widget>[];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        widgets.add(const SizedBox(height: 6));
        continue;
      }

      /// Check for heading (#, ##, ###)
      final headerMatch = RegExp(r'^(#{1,6})\s*(.*)$').firstMatch(trimmed);
      if (headerMatch != null) {
        final headingText = headerMatch.group(2) ?? '';
        widgets.add(
          Padding(
            padding: EdgeInsets.only(
              top: widgets.isNotEmpty ? 10 : 0,
              bottom: 4,
            ),
            child: Text(
              headingText,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: colorScheme.onSurface,
                fontSize: 13,
                letterSpacing: -0.1,
              ),
            ),
          ),
        );
        continue;
      }

      /// Check for bullet points (-, *, +, •)
      final bulletMatch = RegExp(r'^[-*+•]\s*(.*)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        final bulletText = bulletMatch.group(1) ?? '';
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  margin: const EdgeInsets.only(top: 6, right: 8),
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      children: _parseInlineFormatting(bulletText, colorScheme),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      /// Regular paragraph text
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: RichText(
            text: TextSpan(
              children: _parseInlineFormatting(trimmed, colorScheme),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  /// Parses inline bold syntax (**text**) into stylized TextSpan items.
  List<TextSpan> _parseInlineFormatting(
    String text,
    ColorScheme colorScheme,
  ) {
    final spans = <TextSpan>[];
    final parts = text.split('**');

    for (int i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part.isEmpty) continue;

      final isBold = i.isOdd;
      spans.add(
        TextSpan(
          text: part,
          style: TextStyle(
            fontSize: 12,
            height: 1.45,
            color: isBold ? colorScheme.onSurface : colorScheme.onSurfaceVariant,
            fontWeight: isBold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      );
    }

    return spans;
  }
}
