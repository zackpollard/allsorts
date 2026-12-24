import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return loadStrings(
      ReadingPreferences(MemoryStore(), 'zed')
        ..clock.value = ClockFormat.hours24
        ..dates.value = DateOrder.dayFirst,
    );
  });

  final noon = DateTime(2026, 6, 10, 12);

  test('days next to today have a name', () {
    expect(describeDay(DateTime(2026, 6, 9, 23), today: noon), 'Yesterday');
    expect(describeDay(DateTime(2026, 6, 10), today: noon), 'Today');
    expect(describeDay(DateTime(2026, 6, 11, 23), today: noon), 'Tomorrow');
    expect(describeDay(DateTime(2026, 6, 13), today: noon), 'Saturday 13 June');
  });

  group('when a programme is on', () {
    BaseItemDto newProgramme(DateTime start, DateTime? end) => BaseItemDto({
      'Type': 'Program',
      'StartDate': start.toUtc().toIso8601String(),
      if (end != null) 'EndDate': end.toUtc().toIso8601String(),
    });

    test('is from when to when, for today', () {
      final programme = newProgramme(DateTime(2026, 6, 10, 20, 15), DateTime(2026, 6, 10, 21));

      expect(formatAiring(programme, now: noon), '20:15–21:00');
    });

    test('says the day when that is another one', () {
      final programme = newProgramme(DateTime(2026, 6, 12, 20, 15), DateTime(2026, 6, 12, 21));

      expect(formatAiring(programme, now: noon), 'Friday 20:15');
    });

    test('leaves the day out for one that began last night and is still on', () {
      final programme = newProgramme(DateTime(2026, 6, 9, 23, 30), DateTime(2026, 6, 10, 0, 30));

      expect(formatAiring(programme, now: DateTime(2026, 6, 10, 0, 10)), '23:30–00:30');
    });

    test('leaves out what nobody knows', () {
      expect(formatAiring(newProgramme(DateTime(2026, 6, 10, 20, 15), null), now: noon), '20:15');
      expect(formatAiring(const BaseItemDto({'Type': 'Program'}), now: noon), isNull);
    });
  });

  for (final (bits, expected) in [
    (720000, '720 kbps'),
    (2500000, '2.5 Mbps'),
    (18000000, '18 Mbps'),
    (593600000, '594 Mbps'),
  ]) {
    test('writes $expected', () => expect(formatBitrate(bits), expected));
  }

  test('a song says how it sounds, as far as anyone knows', () {
    const song = MediaStream({'Codec': 'flac', 'BitDepth': 24, 'SampleRate': 44100, 'BitRate': 2822000});

    expect(formatAudio(song), ['FLAC', '24 bit', '44.1 kHz', '2.8 Mbps']);
    expect(formatAudio(const MediaStream({'BitDepth': 0, 'BitRate': 192000})), ['192 kbps']);
  });

  for (final (day, age) in [(DateTime(2025, 6, 1), 39), (DateTime(2025, 6, 2), 40), (DateTime(2025, 11, 1), 40)]) {
    test('is $age on $day', () => expect(yearsBetween(DateTime(1985, 6, 2), day), age));
  }

  for (final (range, type, expected) in [
    ('HDR', 'HDR10', 'HDR10'),
    ('HDR', 'HDR10Plus', 'HDR10+'),
    ('HDR', 'HLG', 'HLG'),
    ('HDR', 'DOVI', 'Dolby Vision'),
    ('HDR', 'DOVIWithELHDR10Plus', 'Dolby Vision'),
    ('SDR', 'DOVIWithSDR', 'Dolby Vision'),
    ('HDR', 'DOVIInvalid', 'HDR'),
    ('HDR', null, 'HDR'),
    ('SDR', 'DOVIInvalid', null),
    ('SDR', 'SDR', null),
  ]) {
    test('a picture in $range of the kind $type is ${expected ?? 'nothing special'}', () {
      final video = MediaStream({'Width': 3840, 'Height': 1600, 'VideoRange': range, 'VideoRangeType': ?type});

      expect(formatPicture(video).map((fact) => fact.text), ['4K', ?expected]);
    });
  }

  for (final (type, expected) in const [
    ('SDR', 'SDR'),
    ('HDR10Plus', 'HDR10+'),
    ('DOVI', 'Dolby Vision'),
    ('DOVIWithHDR10', 'Dolby Vision (HDR10)'),
    ('DOVIWithEL', 'Dolby Vision (HDR10)'),
    ('DOVIWithHDR10Plus', 'Dolby Vision (HDR10+)'),
    ('DOVIWithELHDR10Plus', 'Dolby Vision (HDR10+)'),
    ('DOVIWithHLG', 'Dolby Vision (HLG)'),
    ('DOVIWithSDR', 'Dolby Vision (SDR)'),
    ('DOVIInvalid', null),
    ('Something new', 'Something new'),
  ]) {
    test('the colours $type are written as ${expected ?? 'unknown'}', () {
      expect(formatRange(VideoRangeType(type)), expected);
    });
  }

  test('codecs have the name everyone knows them by', () {
    const codecs = ['h264', 'mpeg2video', 'mpeg1video', 'mpeg4', 'eac3', 'wmv3', 'wmav2'];

    expect(codecs.map(formatCodec), ['H.264', 'MPEG-2', 'MPEG-1', 'MPEG-4', 'EAC3', 'WMV 9', 'WMA']);
  });
}
