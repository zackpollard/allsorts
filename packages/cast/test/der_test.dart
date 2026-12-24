import 'package:cast/src/der.dart';
import 'package:test/test.dart';

import 'hex.dart';

void main() {
  test('reads one thing in another', () {
    final [first, second] = Der.read(hex('3007020200ff0101ff')).split(2);

    expect((first.number, second.flag), (BigInt.from(255), true));
    expect(second.whole, hex('0101ff'));
  });

  test('reads lengths of more than one byte', () {
    expect(Der.read(hex('048180${'00' * 128}')).content, hasLength(128));
    expect(Der.read(hex('04820100${'00' * 256}')).content, hasLength(256));
  });

  for (final (what, data) in [
    ('nothing', ''),
    ('two things in place of one', '010100010100'),
    ('something cut off', '040200'),
    ('something without a length', '04'),
    ('a length that is cut off', '0482ff'),
    ('a length without an end', '30800201010000'),
    ('a length of more bytes than it takes', '04810100'),
    ('a length that begins with nothing', '0482008${'0' * 257}'),
    ('a length beyond any message', '0484ffffffff00'),
    ('a kind of more than one byte', '1f810100'),
  ]) {
    test('refuses $what', () => expect(() => Der.read(hex(data)), throwsFormatException));
  }

  for (final (what, data, read) in <(String, String, Object? Function(Der))>[
    ('another kind than expected', '020101', (der) => der.as(Der.bytes)),
    ('another number of parts than expected', '3003020101', (der) => der.split(2)),
    ('a yes that is not quite one', '010101', (der) => der.flag),
    ('a number below zero', '0201ff', (der) => der.number),
    ('a number without digits', '0200', (der) => der.number),
    ('a number that begins with nothing', '02020001', (der) => der.number),
    ('bits that fill no bytes', '03020780', (der) => der.wholeBits),
    ('no bits at all', '0300', (der) => der.wholeBits),
  ]) {
    test('refuses $what', () => expect(() => read(Der.read(hex(data))), throwsFormatException));
  }

  group('time', () {
    Der write(int tag, String text) => Der.read(
      hex(
        '${tag.toRadixString(16).padLeft(2, '0')}${text.length.toRadixString(16).padLeft(2, '0')}'
        '${text.codeUnits.map((unit) => unit.toRadixString(16)).join()}',
      ),
    );

    for (final (tag, text, time) in [
      (Der.shortTime, '250309164439Z', DateTime.utc(2025, 3, 9, 16, 44, 39)),
      (Der.shortTime, '491231235959Z', DateTime.utc(2049, 12, 31, 23, 59, 59)),
      (Der.shortTime, '500101000000Z', DateTime.utc(1950)),
      (Der.longTime, '20500101000000Z', DateTime.utc(2050)),
    ]) {
      test('reads $text', () => expect(write(tag, text).time, time));
    }

    for (final (tag, text) in [
      (Der.shortTime, '20250309164439Z'),
      (Der.longTime, '250309164439Z'),
      (Der.shortTime, '2503091644Z'),
      (Der.shortTime, '250309164439+0100'),
      (Der.bytes, '250309164439Z'),
    ]) {
      test('refuses $text as $tag', () => expect(() => write(tag, text).time, throwsFormatException));
    }
  });
}
