import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

/// Signature Google Pixel expressive wavy soundwave progress slider powered by M3ESlider.
class WavySlider extends StatefulWidget {
  /// Current playback position.
  final Duration position;

  /// Total duration of track.
  final Duration duration;

  /// Whether audio is actively playing.
  final bool isPlaying;

  /// Accent color of the active wave track.
  final Color activeColor;

  /// Background color of inactive track.
  final Color inactiveColor;

  /// Callback when user seeks to a new position.
  final ValueChanged<Duration> onSeek;

  /// Creates wavy slider.
  const WavySlider({
    super.key,
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.activeColor,
    this.inactiveColor = const Color(0x33FFFFFF),
    required this.onSeek,
  });

  @override
  State<WavySlider> createState() => _WavySliderState();
}

class _WavySliderState extends State<WavySlider> {
  double? _dragValue;

  /// Formats duration to mm:ss format.
  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.duration.inMilliseconds;
    final currentMs = _dragValue != null
        ? (_dragValue! * (totalMs > 0 ? totalMs : 1)).round()
        : widget.position.inMilliseconds;

    final progress = totalMs > 0 ? (currentMs / totalMs).clamp(0.0, 1.0) : 0.0;
    final m3eTheme = M3ETheme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        M3ETheme(
          data: m3eTheme.copyWith(
            sliderTheme: m3eTheme.sliderTheme.copyWith(
              height: 24,
              trackHeight: 8,
              handleHeight: 24,
              trackCornerRadius: 4,
              waveAmplitude: 4,
            ),
            colorScheme: m3eTheme.colorScheme.copyWith(
              primary: widget.activeColor,
              secondaryContainer: widget.inactiveColor,
              onSecondaryContainer: widget.inactiveColor,
            ),
          ),
          child: M3ESlider.wavy(
            value: progress,
            min: 0.0,
            max: 1.0,
            size: M3ESliderSize.xs,
            wavelength: 32,
            amplitude: widget.isPlaying ? 1.0 : 0.0,
            enabled: totalMs > 0,
            haptic: M3EHapticFeedback.light,
            semanticLabel: 'Playback progress',
            onChanged: (double val) {
              setState(() {
                _dragValue = val;
              });
            },
            onChangeEnd: (double val) {
              if (totalMs > 0) {
                widget.onSeek(Duration(milliseconds: (val * totalMs).round()));
              }
              setState(() {
                _dragValue = null;
              });
            },
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                _formatDuration(Duration(milliseconds: currentMs)),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                _formatDuration(widget.duration),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
