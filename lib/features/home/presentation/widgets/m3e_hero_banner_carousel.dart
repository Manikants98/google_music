import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/audio/music_player_controller.dart';
import '../../../../models/song_model.dart';

/// Material 3 Expressive Hero Carousel with smooth deceleration and focal snap.
class M3EHeroBannerCarousel extends StatefulWidget {
  /// List of featured songs to display in the carousel.
  final List<SongModel> songs;

  /// Active language filter for contextual queues.
  final String language;

  /// Callback when a song is tapped or its play button is pressed.
  final void Function(SongModel song, List<SongModel> queue) onPlay;

  /// The currently active playing track in the music player.
  final SongModel? currentPlayingSong;

  /// Whether the player is currently playing.
  final bool isPlaying;

  /// Creates a Material 3 Expressive hero carousel.
  const M3EHeroBannerCarousel({
    super.key,
    required this.songs,
    required this.language,
    required this.onPlay,
    this.currentPlayingSong,
    this.isPlaying = false,
  });

  @override
  State<M3EHeroBannerCarousel> createState() => _M3EHeroBannerCarouselState();
}

class _M3EHeroBannerCarouselState extends State<M3EHeroBannerCarousel> {
  final M3ECarouselController _controller = M3ECarouselController();

  Timer? _autoPlayTimer;
  bool _isUserInteracting = false;
  bool _isStepping = false;
  int _currentStep = 0;
  double _dragDelta = 0.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncCurrentStepFromController();
    });
    _startAutoPlay();
  }

  /// Syncs [_currentStep] with the actual scroll offset so restored scroll
  /// positions never cause multi-card jumps on the next swipe.
  void _syncCurrentStepFromController() {
    if (!_controller.hasClients || !_controller.position.hasViewportDimension) {
      return;
    }
    final double stepPixels = _controller.position.viewportDimension / 16.0;
    if (stepPixels > 0) {
      _currentStep = (_controller.offset / stepPixels).round();
    }
  }

  /// Starts the automatic carousel slide timer advancing one card at a time.
  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    _autoPlayTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || _isUserInteracting || _isStepping || widget.songs.isEmpty) {
        return;
      }
      final int songCount = widget.songs.take(15).length;
      if (songCount > 0) {
        _stepBy(1, songCount);
      }
    });
  }

  /// Advances the carousel by strictly one card ([delta] clamped to ±1) with exact slot alignment.
  void _stepBy(int delta, int songCount, {bool withHaptic = false}) {
    if (_isStepping ||
        songCount <= 1 ||
        !_controller.hasClients ||
        !_controller.position.hasViewportDimension) {
      return;
    }
    final double stepPixels = _controller.position.viewportDimension / 16.0;
    if (stepPixels <= 0) return;

    final int clampedDelta = delta.clamp(-1, 1);
    if (clampedDelta == 0) return;

    _syncCurrentStepFromController();

    if (clampedDelta < 0 && _currentStep <= 0) {
      _currentStep = songCount;
      _controller.jumpTo(_currentStep * stepPixels);
    }
    _currentStep += clampedDelta;
    if (_currentStep >= songCount * 100) {
      _currentStep = _currentStep % songCount;
      _controller.jumpTo(_currentStep * stepPixels);
      return;
    }
    if (withHaptic) {
      M3EHaptics.trigger(M3EHapticFeedback.light);
    }
    _isStepping = true;
    _controller
        .animateTo(
          _currentStep * stepPixels,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isStepping = false;
        });
  }

  /// Pauses auto-play while the user is actively touching or dragging.
  void _pauseAutoPlay() {
    _isUserInteracting = true;
    _autoPlayTimer?.cancel();
  }

  /// Resumes auto-play after user releases interaction.
  void _resumeAutoPlay() {
    _isUserInteracting = false;
    _startAutoPlay();
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.songs.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDesktop = MediaQuery.sizeOf(context).width > 850;

    final musicController = Provider.of<MusicPlayerController>(context);
    final rawAccent = musicController.dynamicAccentColor;
    final hsl = HSLColor.fromColor(rawAccent);
    final accent = hsl.lightness < 0.48
        ? hsl
              .withLightness(0.56)
              .withSaturation(hsl.saturation.clamp(0.70, 1.0))
              .toColor()
        : rawAccent;
    final playIconColor = accent.computeLuminance() > 0.55
        ? Colors.black87
        : Colors.white;

    final displaySongs = widget.songs.take(15).toList();
    if (displaySongs.isEmpty) return const SizedBox.shrink();

    final screenWidth = MediaQuery.sizeOf(context).width;
    final double carouselHeight = isDesktop
        ? 340
        : (screenWidth - 48).clamp(300.0, 360.0);

    return SizedBox(
      height: carouselHeight,
      child: Listener(
        onPointerDown: (_) => _pauseAutoPlay(),
        onPointerUp: (_) => _resumeAutoPlay(),
        onPointerCancel: (_) => _resumeAutoPlay(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) {
            _dragDelta = 0.0;
            _pauseAutoPlay();
          },
          onHorizontalDragUpdate: (DragUpdateDetails details) {
            _dragDelta += details.delta.dx;
          },
          onHorizontalDragEnd: (DragEndDetails details) {
            final double velocity = details.primaryVelocity ?? 0.0;
            if (velocity < -180 || _dragDelta < -45) {
              _stepBy(1, displaySongs.length, withHaptic: true);
            } else if (velocity > 180 || _dragDelta > 45) {
              _stepBy(-1, displaySongs.length, withHaptic: true);
            }
            _dragDelta = 0.0;
            _resumeAutoPlay();
          },
          onHorizontalDragCancel: () {
            _dragDelta = 0.0;
            _resumeAutoPlay();
          },
          child: M3ECarouselView.weighted(
            controller: _controller,
            physics: const NeverScrollableScrollPhysics(),
            flexWeights: const <int>[1, 14, 1],
            consumeMaxWeight: false,
            infinite: true,
            itemSnapping: true,
            haptic: M3EHapticFeedback.light,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          onTap: (int index) {
            final song = displaySongs[index % displaySongs.length];
            widget.onPlay(song, displaySongs);
          },
          children: displaySongs.map((SongModel song) {
            final isCurrentActiveTrack =
                widget.currentPlayingSong?.id == song.id;
            final isCurrentPlaying = isCurrentActiveTrack && widget.isPlaying;
            return Stack(
              fit: StackFit.expand,
                    children: <Widget>[
                      CachedNetworkImage(
                        imageUrl: song.thumbnailUrl,
                        memCacheWidth: 600,
                        memCacheHeight: 600,
                        fit: BoxFit.cover,
                        placeholder: (BuildContext context, String url) =>
                            Container(
                              color: colorScheme.surfaceContainerHighest,
                              child: const Center(
                                child: SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                  ),
                                ),
                              ),
                            ),
                        errorWidget:
                            (BuildContext context, String url, Object error) =>
                                Container(
                                  color: colorScheme.surfaceContainerHighest,
                                  child: Center(
                                    child: Icon(
                                      Icons.music_note_rounded,
                                      size: 48,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                      ),

                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: carouselHeight * 0.70,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const <double>[0.0, 0.38, 0.72, 1.0],
                              colors: <Color>[
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.18),
                                Colors.black.withValues(alpha: 0.65),
                                Colors.black.withValues(alpha: 0.92),
                              ],
                            ),
                          ),
                        ),
                      ),

                      Positioned.fill(
                        child: LayoutBuilder(
                          builder: (
                            BuildContext context,
                            BoxConstraints constraints,
                          ) {
                            final double cardWidth = constraints.maxWidth;
                            if (cardWidth < 160) {
                              return const SizedBox.shrink();
                            }
                            final double overlayOpacity =
                                ((cardWidth - 160) / 80).clamp(0.0, 1.0);
                            return Opacity(
                              opacity: overlayOpacity,
                              child: Stack(
                                fit: StackFit.expand,
                                children: <Widget>[
                                  if (isCurrentPlaying)
                                    Positioned(
                                      top: 12,
                                      right: 12,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.75,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          border: Border.all(
                                            color: accent.withValues(
                                              alpha: 0.50,
                                            ),
                                            width: 1,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              Icons.equalizer_rounded,
                                              size: 14,
                                              color: accent,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              'PLAYING',
                                              style: TextStyle(
                                                color: accent,
                                                fontWeight: FontWeight.w800,
                                                fontSize: 10,
                                                letterSpacing: 0.5,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    left: 14,
                                    right: 14,
                                    bottom: 12,
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: <Widget>[
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              Text(
                                                song.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: isDesktop ? 18 : 16,
                                                  letterSpacing: -0.3,
                                                  height: 1.2,
                                                  shadows: <Shadow>[
                                                    Shadow(
                                                      color: Colors.black
                                                          .withValues(
                                                            alpha: 0.65,
                                                          ),
                                                      blurRadius: 4,
                                                      offset: const Offset(
                                                        0,
                                                        1,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                song.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.82),
                                                  fontWeight: FontWeight.w500,
                                                  fontSize: isDesktop ? 13 : 12,
                                                  letterSpacing: -0.1,
                                                  shadows: <Shadow>[
                                                    Shadow(
                                                      color: Colors.black
                                                          .withValues(
                                                            alpha: 0.50,
                                                          ),
                                                      blurRadius: 3,
                                                      offset: const Offset(
                                                        0,
                                                        1,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Container(
                                          width: 44,
                                          height: 44,
                                          decoration: BoxDecoration(
                                            color: accent,
                                            shape: BoxShape.circle,
                                            boxShadow: <BoxShadow>[
                                              BoxShadow(
                                                color: accent.withValues(
                                                  alpha: 0.3,
                                                ),
                                                blurRadius: 12,
                                                offset: const Offset(0, 3),
                                              ),
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: 0.35,
                                                ),
                                                blurRadius: 6,
                                                offset: const Offset(0, 2),
                                              ),
                                            ],
                                          ),
                                          child: Center(
                                            child: Padding(
                                              padding: EdgeInsets.only(
                                                left: isCurrentPlaying ? 0 : 2,
                                              ),
                                              child: Icon(
                                                isCurrentPlaying
                                                    ? Icons.pause_rounded
                                                    : Icons.play_arrow_rounded,
                                                size: 26,
                                                color: playIconColor,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                );
          }).toList(),
          ),
        ),
      ),
    );
  }
}
