import 'package:client/i18n.dart';
import 'package:client/quality_words.dart';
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
    (Quality.custom(CustomQuality(codec: 'av1', lines: 1080, most: 3000000)), 'Custom: AV1 · 1080p · 3 Mbps'),
    (Quality.custom(CustomQuality(lines: 720)), 'Custom: 720p'),
    (Quality.custom(CustomQuality(most: 1500000)), 'Custom: 1.5 Mbps'),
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

  group('what comes', () {
    const chosen = Quality.custom(CustomQuality(codec: 'av1', lines: 1080, most: 3000000));
    const made = StreamFacts(codec: 'av1', width: 1920, height: 804, bitrate: 2900000);
    const other = StreamFacts(codec: 'h264', width: 1920, height: 804);

    List<String> describe(
      QualityForecast forecast, {
      bool isHdr = false,
      bool isChannel = false,
      bool isAdministrator = false,
    }) => [
      for (final sentence in describeForecast(
        [
          (
            forecast: forecast,
            file: MediaSourceInfo({
              'IsInfiniteStream': isChannel,
              'MediaStreams': [
                {'Type': 'Video', 'VideoRange': isHdr ? 'HDR' : 'SDR'},
              ],
            }),
          ),
        ],
        chosen: chosen,
        isAdministrator: isAdministrator,
      ))
        sentence.replaceAll('\u00a0', ' '),
    ];

    for (final (name, forecast, sentences) in const [
      (
        'is said with everything that is known',
        QualityForecast(delivery: Delivery.converted, facts: made, size: 2100000000),
        ['Your server will make: AV1 · 1080p · about 2.9 Mbps · about 2.1 GB'],
      ),
      (
        'is the file that is like it already, and nobody hears how little it has',
        QualityForecast(
          delivery: Delivery.original,
          facts: made,
          size: 2100000000,
          gaps: {QualityGap.fileIsSmaller, QualityGap.fileHasFewerBits},
        ),
        ['The file is like this already, so it comes as it is: AV1 · 1080p · 2.9 Mbps · 2.1 GB'],
      ),
      (
        'is the same picture in another file',
        QualityForecast(delivery: Delivery.repackaged, facts: made),
        ['The picture stays as it is: AV1 · 1080p · about 2.9 Mbps'],
      ),
      (
        'is the file for whom nothing is converted',
        QualityForecast(delivery: Delivery.original, facts: other, gaps: {QualityGap.notAllowed}),
        [
          'You get: H.264 · 1080p',
          "Your server doesn't convert for you, so it comes as it is. An administrator can change that.",
        ],
      ),
      (
        'is another format where that is switched off',
        QualityForecast(delivery: Delivery.converted, facts: other, gaps: {QualityGap.codecSwitchedOff}),
        ['Your server will make: H.264 · 1080p', 'AV1 is switched off on your server, so it sends H.264.'],
      ),
      (
        'is not known where the server does not say, beside what is',
        QualityForecast(delivery: Delivery.converted, gaps: {QualityGap.codecNotPlayed}),
        [
          "Your server doesn't say what it makes of this. You can still use it.",
          "This device doesn't play AV1, so your server picks another format.",
        ],
      ),
    ]) {
      test(name, () => expect(describe(forecast), sentences));
    }

    test('is for an administrator to change', () {
      const forecast = QualityForecast(delivery: Delivery.converted, facts: other, gaps: {QualityGap.codecSwitchedOff});
      expect(
        describe(forecast, isAdministrator: true).last,
        'You can switch it on in the Dashboard, under Playback, Transcoding.',
      );
    });

    test('has no HDR once it is converted', () {
      const kept = QualityForecast(delivery: Delivery.repackaged, facts: made);
      const forecast = QualityForecast(delivery: Delivery.converted, facts: made);
      expect(describe(forecast, isHdr: true).last, 'HDR is lost.');
      expect(describe(kept, isHdr: true), hasLength(1));
    });

    test('shows of a channel only once it plays', () {
      const forecast = QualityForecast(
        delivery: Delivery.converted,
        facts: StreamFacts(),
        gaps: {QualityGap.codecNotInChannels},
      );
      expect(describe(forecast, isChannel: true), [
        'What becomes of a channel only shows once it plays.',
        "Channels don't come in AV1, so your server picks another format.",
      ]);
    });
  });

  group('what comes of several', () {
    const chosen = Quality.custom(CustomQuality(codec: 'av1', lines: 2160, most: 3000000));

    FileForecast of(
      int lines, {
      required int made,
      String codec = 'av1',
      Set<QualityGap> gaps = const {},
      String range = 'SDR',
    }) => (
      forecast: QualityForecast(
        delivery: Delivery.converted,
        facts: StreamFacts(codec: codec, width: made * 16 ~/ 9, height: made),
        size: 1000000000,
        gaps: gaps,
      ),
      file: MediaSourceInfo({
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'h264', 'Width': lines * 16 ~/ 9, 'Height': lines, 'VideoRange': range},
        ],
      }),
    );

    for (final (name, all, sentences) in [
      (
        'has fewer lines only for the one that gets them',
        [
          of(1080, made: 1080),
          of(2160, made: 720, gaps: {QualityGap.fewerLines}),
        ],
        ['Your server will make: AV1 · about 2 GB', '3 Mbps is too little for 4K, so your server makes 720p.'],
      ),
      (
        'has the codec of the one that gets another',
        [
          of(1080, made: 1080, gaps: {QualityGap.codecSwitchedOff}, codec: 'hevc'),
          of(1080, made: 1080),
        ],
        ['Your server will make: 1080p · about 2 GB', 'AV1 is switched off on your server, so it sends HEVC.'],
      ),
      (
        'has each reason with the one that has it',
        [
          of(1080, made: 1080, gaps: {QualityGap.codecSwitchedOff}, codec: 'hevc'),
          of(2160, made: 1080, gaps: {QualityGap.fewerLines}, codec: 'h264'),
        ],
        [
          'Your server will make: 1080p · about 2 GB',
          'AV1 is switched off on your server, so it sends HEVC.',
          '3 Mbps is too little for 4K, so your server makes 1080p.',
        ],
      ),
      (
        'says nothing of one file that has less than the others',
        [
          of(720, made: 720, gaps: {QualityGap.fileIsSmaller}),
          of(2160, made: 720),
        ],
        ['Your server will make: AV1 · 720p · about 2 GB'],
      ),
      (
        'has no HDR where any of them had it',
        [of(1080, made: 1080), of(1080, made: 1080, range: 'HDR')],
        ['Your server will make: AV1 · 1080p · about 2 GB', 'HDR is lost.'],
      ),
    ]) {
      test(name, () {
        final said = describeForecast(all, chosen: chosen, isAdministrator: false);
        expect([for (final sentence in said) sentence.replaceAll('\u00a0', ' ')], sentences);
      });
    }
  });

  test('a bitrate is said in what an hour takes', () => expect(describeHour(4000000), '1.8 GB an hour'));
}
