/// Audio quality presets for streaming and buffering.
enum AudioQuality {
  /// Low bit-rate (~48-96 kbps) data saver stream.
  low,

  /// Standard bit-rate (~128-160 kbps) balanced stream.
  normal,

  /// High bit-rate (~256 kbps AAC) high-fidelity stream.
  high;

  /// User-facing display title.
  String get label => switch (this) {
        AudioQuality.low => 'Data Saver (96 kbps)',
        AudioQuality.normal => 'Standard (160 kbps)',
        AudioQuality.high => 'High Fidelity (256 kbps AAC)',
      };

  /// Concise badge label for settings and chips.
  String get badge => switch (this) {
        AudioQuality.low => 'LOW',
        AudioQuality.normal => 'NORMAL',
        AudioQuality.high => 'HIGH',
      };

  /// Descriptive subtitle explaining data/quality tradeoffs.
  String get description => switch (this) {
        AudioQuality.low => 'Optimized for slow network or limited mobile data',
        AudioQuality.normal => 'Balanced audio quality and fast buffering',
        AudioQuality.high => 'Best audio clarity and rich dynamic range',
      };
}
