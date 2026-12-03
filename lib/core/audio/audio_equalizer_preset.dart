import 'package:material_ui/material_ui.dart';

/// Built-in 5-band equalizer presets with decibel offsets.
enum EqualizerPreset {
  /// Neutral flat response (0 dB across all bands).
  flat,

  /// Enhanced sub-bass and low-end punch.
  bassBoost,

  /// Crisp vocals with lifted highs and warm lows.
  pop,

  /// Energetic V-shaped curve for guitars and drums.
  rock,

  /// Warm mids and smooth treble for acoustic & jazz.
  jazz,

  /// Clear mid-range presence for vocals & podcasts.
  vocal,

  /// Deep sub-bass and sparkling highs for EDM.
  electronic,

  /// User-customized band gains.
  custom;

  /// Display label shown in preset chips.
  String get label => switch (this) {
    EqualizerPreset.flat => 'Flat',
    EqualizerPreset.bassBoost => 'Bass Boost',
    EqualizerPreset.pop => 'Pop',
    EqualizerPreset.rock => 'Rock',
    EqualizerPreset.jazz => 'Jazz',
    EqualizerPreset.vocal => 'Vocal',
    EqualizerPreset.electronic => 'Electronic',
    EqualizerPreset.custom => 'Custom',
  };

  /// Representative icon for the preset chip.
  IconData get icon => switch (this) {
    EqualizerPreset.flat => Icons.horizontal_rule_rounded,
    EqualizerPreset.bassBoost => Icons.speaker_rounded,
    EqualizerPreset.pop => Icons.music_note_rounded,
    EqualizerPreset.rock => Icons.electric_bolt_rounded,
    EqualizerPreset.jazz => Icons.piano_rounded,
    EqualizerPreset.vocal => Icons.mic_rounded,
    EqualizerPreset.electronic => Icons.graphic_eq_rounded,
    EqualizerPreset.custom => Icons.tune_rounded,
  };

  /// 5-band dB gains (60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz).
  List<double> get gainsDb => switch (this) {
    EqualizerPreset.flat => const <double>[0.0, 0.0, 0.0, 0.0, 0.0],
    EqualizerPreset.bassBoost => const <double>[7.5, 4.5, 0.5, 0.0, 1.0],
    EqualizerPreset.pop => const <double>[-1.0, 2.5, 4.5, 3.0, 1.5],
    EqualizerPreset.rock => const <double>[5.0, 2.5, -1.5, 3.5, 5.5],
    EqualizerPreset.jazz => const <double>[3.0, 1.5, -1.0, 2.5, 4.0],
    EqualizerPreset.vocal => const <double>[-2.5, 0.5, 5.0, 4.0, 1.0],
    EqualizerPreset.electronic => const <double>[6.5, 3.5, -0.5, 2.5, 6.0],
    EqualizerPreset.custom => const <double>[0.0, 0.0, 0.0, 0.0, 0.0],
  };

  /// Presets selectable directly by users (excludes [custom]).
  static const List<EqualizerPreset> selectablePresets = <EqualizerPreset>[
    EqualizerPreset.flat,
    EqualizerPreset.bassBoost,
    EqualizerPreset.pop,
    EqualizerPreset.rock,
    EqualizerPreset.jazz,
    EqualizerPreset.vocal,
    EqualizerPreset.electronic,
  ];
}
