import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../audio/music_player_controller.dart';
import 'app_update_info.dart';

/// Dedicated full-screen release notes viewer styled with calm muted tonal surfaces.
class ChangelogScreen extends StatelessWidget {
  /// Release metadata whose changelog is displayed.
  final AppUpdateInfo release;

  /// Creates a changelog screen for [release].
  const ChangelogScreen({super.key, required this.release});

  /// Formats a [DateTime] into a readable month-day-year string.
  static String _formatDate(DateTime? date) {
    if (date == null) return 'Recent release';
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
    final local = date.toLocal();
    return '${months[local.month - 1]} ${local.day}, ${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final opaqueSurface = colorScheme.surface.withValues(alpha: 1.0);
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
    final lines = release.changelog.replaceAll('\r\n', '\n').split('\n');

    return Scaffold(
      backgroundColor: opaqueSurface,
      appBar: AppBar(
        backgroundColor: opaqueSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        title: Text(
          'Changelog',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 40),
        children: <Widget>[
          Container(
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
                  decoration: BoxDecoration(
                    color: tonalBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.new_releases_rounded,
                    size: 20,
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
                            'Google Music v${release.version}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tonalFg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: tonalBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              release.isBeta ? 'Beta' : 'Stable',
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
                        release.title,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        release.fileSizeBytes > 0
                            ? '${_formatDate(release.publishedAt)} • ${release.formattedFileSize}'
                            : _formatDate(release.publishedAt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: lines
                  .map(
                    (line) =>
                        _buildChangelogLine(context, line, tonalFg, tonalBg),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }

  /// Renders an individual markdown line (headings, rules, bullets, inline bold/code).
  Widget _buildChangelogLine(
    BuildContext context,
    String rawLine,
    Color tonalFg,
    Color tonalBg,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final trimmed = rawLine.trim();

    if (trimmed.isEmpty) {
      return const SizedBox(height: 8);
    }

    if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(trimmed)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Divider(
          height: 1,
          color: colorScheme.outlineVariant.withValues(alpha: 0.25),
        ),
      );
    }

    final headerMatch = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(trimmed);
    if (headerMatch != null) {
      final level = headerMatch.group(1)!.length;
      final headingText = headerMatch.group(2)!.trim();

      if (level <= 2) {
        return Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                headingText,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Divider(
                height: 1,
                color: colorScheme.outlineVariant.withValues(alpha: 0.25),
              ),
            ],
          ),
        );
      }

      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Text(
          headingText,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: tonalFg,
          ),
        ),
      );
    }

    if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      final content = trimmed.substring(2).trim();
      return Padding(
        padding: const EdgeInsets.only(bottom: 10, left: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: tonalFg.withValues(alpha: 0.75),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildRichMarkdownText(
                context,
                content,
                baseStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.45,
                ),
                boldColor: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: _buildRichMarkdownText(
        context,
        trimmed,
        baseStyle: theme.textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
          height: 1.45,
        ),
        boldColor: colorScheme.onSurface,
      ),
    );
  }

  /// Parses inline `**bold**` and `` `code` `` markdown tokens into styled [TextSpan]s.
  Widget _buildRichMarkdownText(
    BuildContext context,
    String text, {
    required TextStyle? baseStyle,
    required Color boldColor,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final pattern = RegExp(r'(\*\*[^*]+\*\*|`[^`]+`)');
    final spans = <InlineSpan>[];
    int lastEnd = 0;

    for (final match in pattern.allMatches(text)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: text.substring(lastEnd, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: TextStyle(
              color: boldColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      } else if (token.startsWith('`') && token.endsWith('`')) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: TextStyle(
              color: boldColor,
              fontFamily: 'monospace',
              fontSize: (baseStyle?.fontSize ?? 14) - 1,
              backgroundColor: colorScheme.surfaceContainerHigh,
            ),
          ),
        );
      }
      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastEnd)));
    }

    return Text.rich(
      TextSpan(style: baseStyle, children: spans),
    );
  }
}
