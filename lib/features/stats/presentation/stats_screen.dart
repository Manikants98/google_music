import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/music_player_controller.dart';
import '../../../core/network/artist_service.dart';
import '../../../core/sync/cloud_sync_service.dart';
import '../../../core/widgets/m3e_widgets.dart';

/// Screen presenting user's personal listening statistics, analytics, and music insights.
class StatsScreen extends StatelessWidget {
  /// Creates stats screen.
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = context.watch<MusicPlayerController>();
    final tracker = controller.behaviorTracker;

    final isDesktop = MediaQuery.sizeOf(context).width > 850;
    final hPad = isDesktop ? 24.0 : 12.0;
    final accent = controller.dynamicAccentColor;

    final totalListenSeconds = tracker.totalListenSeconds;
    final totalMinutes = totalListenSeconds ~/ 60;
    final durationHours = totalMinutes ~/ 60;
    final durationRemainingMins = totalMinutes % 60;
    final formattedTime = durationHours > 0
        ? '${durationHours}h ${durationRemainingMins}m'
        : '$totalMinutes mins';

    final totalPlays = tracker.totalPlays;
    final uniqueSongs = tracker.uniqueSongsCount;
    final uniqueArtists = tracker.uniqueArtistsCount;
    final likedCount = controller.likedSongs.length;

    final favArtist = tracker.getFavoriteArtistDetails();
    final topSongs = tracker.getMostPlayedSongs(
      limit: 5,
      fallbackTracks: controller.likedSongs.isNotEmpty
          ? controller.likedSongs
          : controller.history,
    );
    final topArtists = tracker.getTopArtists(limit: 5);
    final langAffinities = tracker.languageAffinities.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        elevation: 0,
        titleSpacing: 1,
        title: Text(
          'Your Activity',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: M3ERefreshIndicator(
        onRefresh: () async {
          await CloudSyncService.instance.syncNow(controller);
        },
        color: colorScheme.primary,
        backgroundColor: colorScheme.surfaceContainerHigh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 8),
          children: <Widget>[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                accent.withValues(alpha: 0.16),
                colorScheme.surfaceContainerHighest,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Stack(
              children: <Widget>[
                Positioned(
                  right: -10,
                  bottom: -15,
                  child: Icon(
                    Icons.graphic_eq_rounded,
                    size: 110,
                    color: accent.withValues(alpha: 0.08),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.timer_outlined,
                          size: 16,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Total Time Listened',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '$totalMinutes',
                      style: TextStyle(
                        fontSize: 48,
                        fontWeight: FontWeight.w900,
                        color: colorScheme.onSurface,
                        height: 1.0,
                        letterSpacing: -1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'minutes • $formattedTime',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _buildMetricCard(
                  icon: Icons.play_arrow_rounded,
                  value: '$totalPlays',
                  label: 'Total Plays',
                  accent: accent,
                  colorScheme: colorScheme,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricCard(
                  icon: Icons.music_note_rounded,
                  value: '$uniqueSongs',
                  label: 'Unique Songs',
                  accent: accent,
                  colorScheme: colorScheme,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _buildMetricCard(
                  icon: Icons.person_rounded,
                  value: '$uniqueArtists',
                  label: 'Unique Artists',
                  accent: accent,
                  colorScheme: colorScheme,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricCard(
                  icon: Icons.favorite_rounded,
                  value: '$likedCount',
                  label: 'Liked Songs',
                  accent: accent,
                  colorScheme: colorScheme,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (favArtist != null) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  accent.withValues(alpha: 0.14),
                  colorScheme.surfaceContainerHighest,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 72,
                    height: 72,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: _ArtistAvatarImage(
                      artistName: favArtist.name,
                      fallbackUrl: favArtist.thumbnailUrl,
                      size: 72,
                      iconSize: 36,
                      placeholderColor: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Your Favourite Artist',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          favArtist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.play_arrow_rounded,
                                    size: 14,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '${favArtist.playCount} times',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (favArtist.dwellSeconds > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.timer_outlined,
                                      size: 13,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      '${favArtist.dwellSeconds ~/ 60}:${(favArtist.dwellSeconds % 60).toString().padLeft(2, '0')}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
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
          ],
          if (topSongs.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'TOP TRACKS',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
            ),
            M3EList(
              color: colorScheme.surfaceContainerHighest,
              outerRadius: 12,
              innerRadius: 4,
              gap: 2,
              itemCount: topSongs.length,
              itemBuilder: (BuildContext context, int index) {
                final song = topSongs[index];
                final plays = tracker.getPlayCount(song.id);
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 24,
                        child: Text(
                          '#${index + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: index == 0
                                ? accent
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      M3EAlbumArt(
                        imageUrl: song.thumbnailUrl,
                        size: 44,
                        radius: 12,
                        elevation: 1,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (plays > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '$plays plays',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
          if (topArtists.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'TOP ARTISTS',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
            ),
            M3EList(
              color: colorScheme.surfaceContainerHighest,
              outerRadius: 12,
              innerRadius: 4,
              gap: 2,
              itemCount: topArtists.length,
              itemBuilder: (BuildContext context, int index) {
                final artist = topArtists[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 24,
                        child: Text(
                          '#${index + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: index == 0
                                ? accent
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 44,
                        height: 44,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: _ArtistAvatarImage(
                          artistName: artist.name,
                          fallbackUrl: artist.thumbnailUrl,
                          size: 44,
                          iconSize: 22,
                          placeholderColor: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
          if (langAffinities.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'YOUR VIBES & GENRES',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Wrap(
                spacing: 5,
                runSpacing: 5,
                children: langAffinities.map((entry) {
                  final capitalized =
                      entry.key[0].toUpperCase() + entry.key.substring(1);
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.graphic_eq_rounded, size: 14, color: accent),
                        const SizedBox(width: 6),
                        Text(
                          capitalized,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
          const SizedBox(height: 100),
        ],
        ),
      ),
    );
  }

  Widget _buildMetricCard({
    required IconData icon,
    required String value,
    required String label,
    required Color accent,
    required ColorScheme colorScheme,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: accent, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: colorScheme.onSurface,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders an artist portrait with network fallback to a track thumbnail and placeholder icon.
class _ArtistAvatarImage extends StatefulWidget {
  final String artistName;
  final String? fallbackUrl;
  final double size;
  final double iconSize;
  final Color placeholderColor;

  const _ArtistAvatarImage({
    required this.artistName,
    required this.fallbackUrl,
    required this.size,
    required this.iconSize,
    required this.placeholderColor,
  });

  @override
  State<_ArtistAvatarImage> createState() => _ArtistAvatarImageState();
}

class _ArtistAvatarImageState extends State<_ArtistAvatarImage> {
  late Future<String?> _avatarFuture;

  @override
  void initState() {
    super.initState();
    _avatarFuture = ArtistService.fetchArtistAvatar(widget.artistName);
  }

  @override
  void didUpdateWidget(covariant _ArtistAvatarImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artistName != widget.artistName) {
      _avatarFuture = ArtistService.fetchArtistAvatar(widget.artistName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget placeholder = Icon(
      Icons.person_rounded,
      color: widget.placeholderColor,
      size: widget.iconSize,
    );

    return FutureBuilder<String?>(
      future: _avatarFuture,
      builder: (BuildContext context, AsyncSnapshot<String?> snapshot) {
        final String? primary = snapshot.data;
        final String? fallback = widget.fallbackUrl;
        if (primary != null && primary.isNotEmpty) {
          return Image.network(
            primary,
            width: widget.size,
            height: widget.size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) {
              if (fallback != null && fallback.isNotEmpty) {
                return Image.network(
                  fallback,
                  width: widget.size,
                  height: widget.size,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => placeholder,
                );
              }
              return placeholder;
            },
          );
        }
        if (fallback != null && fallback.isNotEmpty) {
          return Image.network(
            fallback,
            width: widget.size,
            height: widget.size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );
        }
        return placeholder;
      },
    );
  }
}
