import 'package:easylink/v2.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'upgrade preserves media preferences without adding microphone access',
    () {
      final prefs = Preferences()
        ..restoreMedia(['system', '480', 'off', 'off', 'yes', 'no']);
      expect(prefs.withMic, isFalse);
      expect(prefs.echo, isTrue);
      expect(prefs.gain, isTrue);
      expect(prefs.audioOutput, isTrue);
      expect(prefs.backgroundMedia, isFalse);
      prefs.backgroundMedia = true;
      prefs.echo = false;
      prefs.gain = false;
      prefs.videoOutput = false;
      prefs.withMic = true;
      final restored = Preferences()
        ..restoreMedia(prefs.serialize().split('\n'));
      expect(restored.backgroundMedia, isTrue);
      expect(restored.height, 480);
      expect(restored.noise, isFalse);
      expect(restored.discoverable, isFalse);
      expect(restored.hints, {true});
      expect(restored.echo, isFalse);
      expect(restored.gain, isFalse);
      expect(restored.videoOutput, isFalse);
      expect(restored.audioOutput, isTrue);
      expect(restored.withMic, isTrue);
    },
  );
}
