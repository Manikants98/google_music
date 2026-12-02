import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/audio/audio_equalizer_preset.dart';
import '../../../core/audio/music_player_controller.dart';
import '../../../core/widgets/m3e_widgets.dart';

/// Material 3 Expressive bottom sheet for the 5-band Equalizer, presets, and Loudness Boost.
class EqualizerSheet extends StatelessWidget {
  /// Creates the equalizer bottom sheet.
  const EqualizerSheet({super.key});

  /// Displays the [EqualizerSheet] modal bottom sheet.
  static Future<void> show(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colorScheme.surfaceContainerHighest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const EqualizerSheet(),
    );
  }

  /// Formats frequency in Hz into a compact label (e.g. '60 Hz', '3.6k').
  static String _formatFrequency(double hz) {
    if (hz >= 1000) {
      final khz = hz / 1000;
      return khz == khz.roundToDouble()
          ? '${khz.toInt()}k'
          : '${khz.toStringAsFixed(1)}k';
    }
    return '${hz.round()} Hz';
  }

  /// Formats decibel gain with explicit sign.
  static String _formatDb(double db) {
    final rounded = db.toStringAsFixed(1);
    if (db > 0.05) return '+$rounded';
    return rounded;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = context.watch<MusicPlayerController>();
    final enabled = controller.isEqualizerEnabled;
    final gains = controller.eqBandGains;
    final freqs = controller.eqBandFrequenciesHz;
    final minDb = controller.eqMinDb;
    final maxDb = controller.eqMaxDb;
    final boostDb = controller.loudnessBoostDb;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            M3ESheetHeader(
              icon: Icons.equalizer_rounded,
              title: 'Equalizer',
              subtitle: enabled
                  ? '${controller.eqPreset.label} • Active'
                  : 'Tap switch to enable audio effects',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    tooltip: 'Reset Equalizer',
                    icon: Icon(
                      Icons.restart_alt_rounded,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    onPressed: () {
                      M3EHaptics.trigger(M3EHapticFeedback.light);
                      controller.resetEqualizer();
                    },
                  ),
                  Switch(
                    value: enabled,
                    activeThumbColor: colorScheme.onPrimaryContainer,
                    activeTrackColor: colorScheme.primaryContainer,
                    onChanged: (val) {
                      M3EHaptics.trigger(M3EHapticFeedback.light);
                      controller.setEqualizerEnabled(val);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: EqualizerPreset.selectablePresets.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final preset = EqualizerPreset.selectablePresets[index];
                  final selected = controller.eqPreset == preset;
                  return M3EChip(
                    label: preset.label,
                    type: M3EChipType.filter,
                    selected: selected,
                    onPressed: () {
                      M3EHaptics.trigger(M3EHapticFeedback.light);
                      if (!enabled) {
                        controller.setEqualizerEnabled(true);
                      }
                      controller.setEqualizerPreset(preset);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1.0 : 0.45,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List<Widget>.generate(gains.length, (index) {
                        final db = gains[index];
                        final hz = index < freqs.length ? freqs[index] : 1000.0;
                        return Expanded(
                          child: Column(
                            children: <Widget>[
                              Text(
                                _formatDb(db),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: enabled
                                      ? colorScheme.primary
                                      : colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              SizedBox(
                                height: 156,
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: M3ESlider(
                                    value: db.clamp(minDb, maxDb),
                                    min: minDb,
                                    max: maxDb,
                                    size: M3ESliderSize.xs,
                                    haptic: M3EHapticFeedback.light,
                                    onChanged: (val) {
                                      if (!enabled) {
                                        controller.setEqualizerEnabled(true);
                                      }
                                      controller.setEqualizerBandGain(
                                        index,
                                        val,
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _formatFrequency(hz),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: enabled ? 1.0 : 0.45,
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const M3ETonalIcon(
                          icon: Icons.volume_up_rounded,
                          size: 36,
                          iconSize: 18,
                          radius: 10,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                'Loudness Boost',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Enhances overall output & punch',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            boostDb > 0.05
                                ? '+${boostDb.toStringAsFixed(1)} dB'
                                : 'Off',
                            style: TextStyle(
                              color: colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    M3ESlider(
                      value: boostDb,
                      min: 0.0,
                      max: 10.0,
                      divisions: 20,
                      size: M3ESliderSize.xs,
                      haptic: M3EHapticFeedback.light,
                      onChanged: (val) {
                        if (!enabled) {
                          controller.setEqualizerEnabled(true);
                        }
                        controller.setLoudnessBoostDb(val);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
