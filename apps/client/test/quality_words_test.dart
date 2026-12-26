import 'package:client/i18n.dart';
import 'package:client/quality_words.dart';
import 'package:client/screens/settings/playback_settings.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

/// What a quality is called, and why something else comes.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return loadStrings(ReadingPreferences(MemoryStore(), 'zed'));
  });

  for (final (facts, words) in const [
    (StreamFacts(codec: 'av1', width: 1920, height: 804, bitrate: 3000000), 'AV1 · 1080p · 3 Mbps'),
    (StreamFacts(codec: 'hevc', width: 3840, height: 2160, bitrate: 15400000), 'HEVC · 4K · 15.4 Mbps'),
    (StreamFacts(codec: 'aac', bitrate: 128000), 'AAC · 128 kbps'),
    (StreamFacts(), ''),
  ]) {
    test('what is known of $facts is said', () => expect(describeFacts(facts), words));
  }

  for (final (quality, words) in const [
    (Quality.custom(CustomQuality(codec: 'av1', lines: 1080, most: 3000000)), 'AV1 · 1080p · 3 Mbps'),
    (Quality.custom(CustomQuality(lines: 720)), '720p'),
    (Quality.custom(CustomQuality(most: 1500000)), '1.5 Mbps'),
    (Quality.upTo(1500000), 'Up to 1.5 Mbps'),
    (Quality.automatic, 'As fast as the connection allows'),
  ]) {
    test('$quality is called $words', () => expect(describeQuality(quality), words));
  }

  group('why something else comes', () {
    final file = MediaSourceInfo({
      'Bitrate': 2000000,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'h264', 'Width': 1920, 'Height': 1080},
      ],
    });
    const chosen = Quality.custom(CustomQuality(codec: 'av1', lines: 2160, most: 1000000));
    const facts = StreamFacts(codec: 'hevc', width: 1280, height: 720);
    for (final (gap, words) in const [
      (
        QualityGap.notAllowed,
        "Your server doesn't convert for you, so it comes as it is. An administrator can change that.",
      ),
      (QualityGap.impossible, "Your server can't convert it, so it comes as it is."),
      (QualityGap.codecSwitchedOff, 'AV1 is switched off on your server, so it sends HEVC.'),
      (QualityGap.codecNotPlayed, "This device doesn't play AV1, so your server picks another format."),
      (QualityGap.codecNotInChannels, "Channels don't come in AV1, so your server picks another format."),
      // No more than the file has, whatever was chosen.
      (QualityGap.fewerLines, '1 Mbps is too little for 1080p, so your server makes 720p.'),
      (QualityGap.fileIsSmaller, 'The file has no more than 1080p.'),
      (QualityGap.fileHasFewerBits, 'The file has no more than 2 Mbps.'),
    ]) {
      test('is said of ${gap.name}', () {
        expect(describeGap(gap, chosen: chosen, file: file, facts: facts), words);
      });
    }
  });
}
