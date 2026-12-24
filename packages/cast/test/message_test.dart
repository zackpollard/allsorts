import 'dart:convert';
import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:test/test.dart';

import 'hex.dart';

/// What Google's own library makes of the two messages below.
const _ping =
    '000000540800120873656e6465722d311a0a72656365697665722d30222775726e3a782d636173743a636f6d2e676f6f676c652e6361737'
    '42e74702e6865617274626561742800320f7b2274797065223a2250494e47227d';
const _binary =
    '000000490800120873656e6465722d311a0a72656365697665722d30222875726e3a782d636173743a636f6d2e676f6f676c652e6361737'
    '42e74702e6465766963656175746828013a03010203';

void main() {
  CastMessage say(String text, {String namespace = heartbeatNamespace}) =>
      CastMessage(source: 'sender-1', target: castDevice, namespace: namespace, text: text);

  group('write', () {
    test('makes the same of a message as the library of Google', () {
      final ping = CastMessage.words(
        source: 'sender-1',
        target: castDevice,
        namespace: heartbeatNamespace,
        words: {'type': 'PING'},
      );
      final proof = CastMessage.bytes(
        source: 'sender-1',
        target: castDevice,
        namespace: proofNamespace,
        bytes: Uint8List.fromList([1, 2, 3]),
      );

      expect(ping.write(), hex(_ping));
      expect(proof.write(), hex(_binary));
    });

    test('takes no message that a device would hang up on', () {
      final room = longestMessage - say('').write().length + lengthBytes - 2;

      expect(say('x' * room).write(), hasLength(lengthBytes + longestMessage));
      expect(() => say('x' * (room + 1)).write(), throwsArgumentError);
    });
  });

  group('add', () {
    final names = {'größe': '東京 🎬'};
    final both = Uint8List.fromList([...say(jsonEncode(names)).write(), ...hex(_binary)]);

    void expectBoth(List<CastMessage> messages) {
      expect(messages, hasLength(2));
      expect(messages.first.words, names);
      expect(messages.last.words, isNull);
      expect(messages.last.bytes, [1, 2, 3]);
      expect((messages.last.source, messages.last.target), ('sender-1', castDevice));
    }

    test('puts messages together wherever they were cut', () {
      for (var cut = 0; cut <= both.length; cut++) {
        final sut = MessageReader();

        expectBoth([...sut.add(both.sublist(0, cut)), ...sut.add(both.sublist(cut))]);
      }
    });

    test('puts them together out of single bytes', () {
      final sut = MessageReader();

      expectBoth([
        for (final byte in both) ...sut.add(Uint8List.fromList([byte])),
      ]);
    });

    test('waits for the longest message, and for none that is longer', () {
      List<CastMessage> begin(int length) =>
          MessageReader().add(Uint8List(4)..buffer.asByteData().setUint32(0, length));

      expect(begin(longestMessage), isEmpty);
      expect(() => begin(longestMessage + 1), throwsFormatException);
    });

    test('takes words that are none as the text they are', () {
      for (final text in ['', 'hello', '[1]', '{"type":']) {
        final message = MessageReader().add(say(text).write()).single;

        expect((message.text, message.words), (text, null));
      }
    });
  });

  group('read', () {
    final whole = hex(_ping).sublist(lengthBytes);

    test('passes over fields that came later', () {
      final longer = [...whole, 0x40, 0x01, 0x4d, 1, 2, 3, 4, 0x51, 1, 2, 3, 4, 5, 6, 7, 8, 0x5a, 1, 9];

      expect(CastMessage.read(Uint8List.fromList(longer)).words, {'type': 'PING'});
    });

    for (final (what, data) in <(String, List<int>)>[
      ('nothing at all', []),
      ('only its version', [0x08, 0x00]),
      ('a number that never ends', List.filled(11, 0xff)),
      ('a kind of field that nobody knows', [...whole, 0x0b]),
      ('a text of more than there is', [...whole, 0x32, 0x7f, 1]),
      ('a text of a negative length', [...whole, 0x32, ...List.filled(9, 0xff), 0x01]),
      ('letters that are none', [...whole, 0x32, 1, 0xff]),
    ]) {
      test('refuses $what', () {
        expect(() => CastMessage.read(Uint8List.fromList(data)), throwsFormatException);
      });
    }

    test('refuses one that was cut off, wherever', () {
      for (var length = 0; length < whole.length; length++) {
        expect(() => CastMessage.read(whole.sublist(0, length)), throwsFormatException);
      }
    });
  });
}
