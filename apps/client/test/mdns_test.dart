import 'dart:math';
import 'dart:typed_data';

import 'package:client/platform/shared/mdns.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pretended_cast.dart';

/// What python-zeroconf writes for a Chromecast and a group of speakers. It shortens names wherever it can.
const _answer =
    '0000840000000002000000060b5f676f6f676c6563617374045f746370056c6f63616c00000c000100000078000f0c4368726f6d656361'
    '73742d31c00cc00c000c000100000078001613476f6f676c652d436173742d47726f75702d32c00cc02e00100001000011940041076964'
    '3d303132330d6d643d4368726f6d65636173740576653d303518666e3d576f686e7a696d6d657220e2809320e69db1e4baac0763613d34'
    '3130310372733dc02e00210001000000780015000000001f490c6368726f6d65636173742d31c01dc0be00010001000000780004c00002'
    '07c049001000010000119400410769643d30313233146d643d476f6f676c6520436173742047726f75700576653d303511666e3d557073'
    '7461697273203d20616c6c0763613d343130310372733dc0490021000100000078001c000000007dbb13676f6f676c652d636173742d67'
    '726f75702d32c01dc13c00010001000000780004c0000207';

Uint8List _hex(String digits) =>
    Uint8List.fromList([for (var i = 0; i < digits.length; i += 2) int.parse(digits.substring(i, i + 2), radix: 16)]);

/// Somebody whose name begins at the last of so many pointers, each of which leads to the one before it. Every one of them adds
/// the [label], if there is one.
Uint8List _chain(int pointers, {String? label}) {
  // The first name is there: an answer begins with 12 bytes, and the record around the chain with 13.
  var place = 25, next = 26;
  final chain = [0];
  for (var i = 0; i < pointers; i++) {
    final part = [
      if (label != null) ...[label.length, ...label.codeUnits],
      0xc0 | place >> 8,
      place & 0xff,
    ];
    place = next;
    next += part.length;
    chain.addAll(part);
  }
  return writeAnswer([
    writeRecord('a', 47, chain),
    writeRecord('one', 12, [0xc0 | place >> 8, place & 0xff]),
  ]);
}

void main() {
  test('reads what another program has written', () {
    final records = Mdns.read(_hex(_answer));

    expect(records.whereType<MdnsService>().map((record) => record.service), [
      'chromecast-1._googlecast._tcp.local',
      'google-cast-group-2._googlecast._tcp.local',
    ]);
    expect(records.whereType<MdnsPlace>().map((record) => (record.owner, record.host, record.port)), [
      ('chromecast-1._googlecast._tcp.local', 'chromecast-1.local', 8009),
      ('google-cast-group-2._googlecast._tcp.local', 'google-cast-group-2.local', 32187),
    ]);
    expect(records.whereType<MdnsTexts>().map((record) => record.texts['fn']), ['Wohnzimmer – 東京', 'Upstairs = all']);
    expect(records.whereType<MdnsAddress>().map((record) => record.address.address), ['192.0.2.7', '192.0.2.7']);
    expect(records.where((record) => record.isOver), isEmpty);
  });

  test('asks as other programs do', () {
    final question = _hex('0000000000010000000000000b5f676f6f676c6563617374045f746370056c6f63616c00000c0001');

    expect(Mdns.ask('_googlecast._tcp.local'), question);
    expect(Mdns.ask('_googlecast._tcp.local', toMe: true), [...question.take(question.length - 2), 0x80, 1]);
  });

  test('hears who says goodbye', () {
    final records = Mdns.read(PretendedCast('one').goodbye);

    expect(records.single.isOver, isTrue);
  });

  test('takes the first of two texts with one name', () {
    final texts = [3, ...'A=1'.codeUnits, 3, ...'a=2'.codeUnits, 1, ...'b'.codeUnits, 0];

    final records = Mdns.read(writeAnswer([writeRecord('one', 16, texts)]));

    expect((records.single as MdnsTexts).texts, {'a': '1', 'b': '', '': ''});
  });

  test('goes over what it does not know', () {
    final cast = PretendedCast('one');

    final records = Mdns.read(
      writeAnswer([
        writeRecord('one.local', 47, [1, 2, 3]),
        cast.pointer,
      ]),
    );

    expect(records.single, isA<MdnsService>());
  });

  test('reads a name that is put together from many places', () {
    const parts = 32;

    final records = Mdns.read(_chain(parts, label: 'a'));

    expect((records.single as MdnsService).service, List.filled(parts, 'a').join('.'));
  });

  test('no question is an answer', () {
    expect(Mdns.read(Mdns.ask('_googlecast._tcp.local')), isEmpty);
  });

  group('takes nothing from', () {
    List<int> pointAt(int place) => [0xc0 | place >> 8, place & 0xff];
    // An answer begins with 12 bytes, so the first name in it is there.
    for (final (name, answer) in [
      ('nobody', Uint8List(0)),
      ('a name that leads to itself', writeAnswer([Uint8List.fromList(pointAt(12))])),
      (
        'a name that leads further down',
        writeAnswer([
          Uint8List.fromList([...pointAt(14), ...writeName('one')]),
        ]),
      ),
      ('a name that leads from place to place without an end in sight', _chain(1000)),
      ('more than anybody may say in one go', writeAnswer([for (var i = 0; i < 200; i++) PretendedCast('$i').pointer])),
      ('a name beyond the end', writeAnswer([Uint8List.fromList(pointAt(0x3fff))])),
      ('a name that is too long', writeAnswer([writeRecord(List.filled(9, 'a' * 60).join('.'), 12, writeName('one'))])),
      ('a label of a kind that nobody uses', writeAnswer([writeRecord('a' * 64, 12, writeName('one'))])),
      ('more records than there are', writeAnswer([PretendedCast('one').pointer])..[7] = 200),
      (
        'an address of three numbers',
        writeAnswer([
          writeRecord('one.local', 1, [10, 0, 0]),
        ]),
      ),
      (
        'a text that is longer than all of them',
        writeAnswer([
          writeRecord('one', 16, [9, 65]),
        ]),
      ),
    ]) {
      test(name, () => expect(Mdns.read(answer), isEmpty));
    }
  });

  test('two names that lead to each other come to an end', () {
    final circle = writeAnswer([
      Uint8List.fromList([1, 97, 0xc0, 16, 0, 12, 0, 1, 0, 0, 0, 1, 0, 2, 0xc0, 12]),
    ]);

    expect(Mdns.read(circle), isEmpty);
  });

  test('an answer that is cut off anywhere is none', () {
    final answer = _hex(_answer);

    for (var length = 0; length < answer.length; length++) {
      expect(Mdns.read(Uint8List.sublistView(answer, 0, length)), isEmpty, reason: 'after $length bytes');
    }
  });

  test('noise never breaks it', () {
    final random = Random(7);
    final answer = _hex(_answer);
    for (var i = 0; i < 20000; i++) {
      final damaged = Uint8List.fromList(answer);
      for (var j = random.nextInt(6); j >= 0; j--) {
        damaged[2 + random.nextInt(damaged.length - 2)] = random.nextInt(256);
      }
      expect(() => Mdns.read(damaged), returnsNormally);
    }
  });
}
