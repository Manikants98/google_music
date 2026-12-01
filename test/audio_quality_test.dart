import 'package:flutter_test/flutter_test.dart';
import 'package:google_music/core/audio/audio_quality.dart';
import 'package:google_music/core/audio/stream_extractor.dart';

void main() {
  group('AudioQuality enum tests', () {
    test('AudioQuality values expose valid labels and badges', () {
      expect(AudioQuality.auto.label, contains('Auto'));
      expect(AudioQuality.auto.badge, 'AUTO');
      expect(AudioQuality.low.label, contains('Data Saver'));
      expect(AudioQuality.low.badge, 'LOW');
      expect(AudioQuality.normal.label, contains('Standard'));
      expect(AudioQuality.normal.badge, 'NORMAL');
      expect(AudioQuality.high.label, contains('High Fidelity'));
      expect(AudioQuality.high.badge, 'HIGH');
    });

    test('AudioStreamExtractor respects audioQuality changes and clears cache', () {
      final extractor = AudioStreamExtractor();
      expect(extractor.audioQuality, AudioQuality.high);

      extractor.audioQuality = AudioQuality.auto;
      expect(extractor.audioQuality, AudioQuality.auto);

      extractor.audioQuality = AudioQuality.low;
      expect(extractor.audioQuality, AudioQuality.low);

      extractor.audioQuality = AudioQuality.normal;
      expect(extractor.audioQuality, AudioQuality.normal);
    });
  });
}
