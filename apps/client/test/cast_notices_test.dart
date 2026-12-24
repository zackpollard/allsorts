import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/shared/cast_notices.dart';
import 'package:client/platform/shared/mdns.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pretended_cast.dart';

void main() {
  group('CastNotices', () {
    late CastNotices sut;
    setUp(() => sut = CastNotices());

    void hear(Uint8List answer, {String from = '192.168.1.20', int network = 3}) =>
        sut.hear(Mdns.read(answer), from: InternetAddress(from), network: network);

    Iterable<String> names() => sut.neighbours.map((neighbour) => neighbour.name);

    String? address() => sut.neighbours.singleOrNull?.address;

    PretendedCast newCast(String id, {String? name, int port = 8009, List<String> at = const ['192.168.1.20']}) =>
        PretendedCast(id, name: name, port: port, at: at);

    test('knows everything that a device says', () {
      hear(newCast('one', name: 'Living room').notice);

      expect(sut.neighbours, [
        (id: 'one', name: 'Living room', model: 'Chromecast', address: '192.168.1.20', port: 8009, hasPicture: true),
      ]);
    });

    test('tells two with one name apart, and a group of speakers from the speaker that leads it', () {
      final answers = [newCast('one', name: 'Kitchen'), newCast('two', name: 'Kitchen'), newCast('all', port: 32187)];
      answers.map((cast) => cast.notice).forEach(hear);

      expect(sut.neighbours.map((neighbour) => (neighbour.id, neighbour.name, neighbour.port)), [
        ('one', 'Kitchen', 8009),
        ('two', 'Kitchen', 8009),
        ('all', 'all', 32187),
      ]);
    });

    test('waits for what comes in another answer', () {
      final cast = newCast('one');

      hear(writeAnswer([cast.pointer, cast.place]));
      hear(writeAnswer([cast.texts]));
      expect(names(), isEmpty);

      hear(writeAnswer(cast.whereabouts));
      expect(names(), ['one']);
    });

    test('hears of a new name by itself', () {
      final cast = newCast('one');
      hear(cast.notice);

      cast.name = 'Bedroom';
      hear(writeAnswer([cast.texts]));

      expect(names(), ['Bedroom']);
    });

    group('of one that answers from two places keeps the first', () {
      const cable = '192.168.1.20', wifi = '192.168.1.21';
      final atCable = newCast('one', at: [cable]), atWifi = newCast('one', at: [wifi]);

      test('for as long as that is heard now and then, whichever is quicker', () {
        hear(atCable.notice, from: cable);

        for (var round = 0; round < 10; round++) {
          for (var question = 0; question < 3; question++) {
            sut.ask();
            hear(atWifi.notice, from: wifi);
            expect(address(), cable);
          }
          hear(atCable.notice, from: cable);
          expect(address(), cable);
        }
      });

      test('until it is not heard any more, and then stays with the other', () {
        hear(atCable.notice, from: cable);
        for (var question = 0; question < 4; question++) {
          sut.ask();
          expect(address(), cable);
          hear(atWifi.notice, from: wifi);
        }
        expect(address(), wifi);

        sut.ask();
        hear(atCable.notice, from: cable);
        expect(address(), wifi);
      });

      test('until the next question after this computer has left a network', () {
        hear(atCable.notice, from: cable);

        sut
          ..doubt()
          ..ask();
        hear(atWifi.notice, from: wifi);
        expect(address(), cable);
        sut.ask();
        hear(atWifi.notice, from: wifi);

        expect(address(), wifi);
      });
    });

    test('forgets who says goodbye, and nobody else', () {
      hear(newCast('one').notice);
      hear(newCast('two').notice);

      hear(newCast('one').goodbye);

      expect(names(), ['two']);
    });

    test('goes on when a device says goodbye that was never there', () {
      hear(newCast('one').goodbye);

      expect(names(), isEmpty);
    });

    test('has nobody disappear who misses three questions', () {
      final cast = newCast('one');
      hear(cast.notice);
      for (var round = 0; round < 3; round++) {
        for (var question = 0; question < 3; question++) {
          sut.ask();
          expect(names(), ['one']);
        }
        hear(cast.notice);
      }
    });

    test('forgets who misses a fourth one', () {
      hear(newCast('one').notice);
      for (var question = 0; question < 4; question++) {
        sut.ask();
      }

      expect(names(), isEmpty);
    });

    test('has everybody answer once more after leaving a network', () {
      final stays = newCast('stays');
      hear(stays.notice);
      hear(newCast('gone').notice);

      sut
        ..doubt()
        ..ask();
      expect(names(), ['stays', 'gone']);
      hear(stays.notice);
      sut.ask();

      expect(names(), ['stays']);
    });

    group('of several addresses takes', () {
      const old = '192.168.1.20', other = '10.0.0.4', long = 'fd00::20', near = 'fe80::20';
      for (final (name, at, from, chosen) in [
        ('the one that the answer came from', [other, old], old, old),
        ('one that is announced, when a router passed the answer on', [old, long], '192.168.1.1', old),
        ('one of the kind that works here', [old, long], 'fd00::1', long),
        ('whatever there is', [old], 'fd00::1', old),
        ('one that only counts in its network, and says in which', [near], near, 'fe80::20%3'),
      ]) {
        test(name, () {
          hear(newCast('one', at: at).notice, from: from);

          expect(address(), chosen);
        });
      }

      test('the older kind when both answer, and the newer one once the older does not any more', () {
        final cast = newCast('one', at: [old, long]);

        hear(cast.notice, from: long);
        expect(address(), long);
        hear(cast.notice, from: old);
        expect(address(), old);

        for (var question = 0; question < 4; question++) {
          sut.ask();
          hear(cast.notice, from: long);
        }
        expect(address(), long);
      });
    });

    for (final wrong in ['0.0.0.0', '255.255.255.255', '224.0.0.251', '127.0.0.1', '::', '::1', 'ff02::fb']) {
      test('does not believe that somebody is at $wrong', () {
        hear(newCast('one', at: [wrong]).notice);

        expect(names(), isEmpty);
      });
    }

    test('believes a device on this very computer', () {
      hear(newCast('one', at: ['127.0.0.1']).notice, from: '127.0.0.1');

      expect(address(), '127.0.0.1');
    });

    test('listens to nobody who is something else', () {
      final printer = writeRecord('_ipp._tcp.local', 12, writeName('one.$castService'));
      final cast = newCast('one');

      hear(writeAnswer([printer, cast.texts, cast.place, ...cast.whereabouts]));

      expect(names(), isEmpty);
    });

    test('has room for a home, and not for ten thousand', () {
      for (var i = 0; i < 10000; i++) {
        hear(newCast('$i').notice);
      }

      expect(names().length, 200);
    });
  });

  group('readCastTexts', () {
    CastNeighbour? read(Map<String, String> texts, {int port = 8009}) =>
        readCastTexts({'id': 'one', 'fn': 'Kitchen', ...texts}, address: '192.168.1.20', port: port);

    for (final (abilities, hasPicture) in [
      ('4101', true),
      ('463365', true),
      ('199172', false),
      ('199204', false),
      ('0', false),
      ('', true),
      ('many', true),
      ('99999999999999999999999', true),
    ]) {
      test('a device with the abilities "$abilities" has ${hasPicture ? 'a' : 'no'} picture', () {
        expect(read({'ca': abilities})?.hasPicture, hasPicture);
      });
    }

    test('goes by the model when there is no name', () {
      expect(read({'fn': ' ', 'md': 'Nest Audio'})?.name, 'Nest Audio');
    });

    test('leaves out of a name what would break a line or turn it around', () {
      expect(read({'fn': '\u202eKit\nchen\u0000 👨‍👩‍👧 \u2066'})?.name, 'Kitchen 👨‍👩‍👧');
    });

    for (final (what, texts, port) in [
      ('an ID', {'id': ''}, 8009),
      ('any name', {'fn': '\u0007'}, 8009),
      ('a port', const <String, String>{}, 0),
      ('a port that exists', const <String, String>{}, 70000),
    ]) {
      test('has no use for a device without $what', () => expect(read(texts, port: port), isNull));
    }
  });

  group('CastRoll', () {
    CastNeighbour newNeighbour(String id, {String name = 'Kitchen', String address = '192.168.1.20'}) =>
        (id: id, name: name, model: '', address: address, port: 8009, hasPicture: true);

    late CastRoll sut;
    setUp(() => sut = CastRoll());

    Iterable<String>? update(List<CastNeighbour> neighbours) =>
        sut.update(neighbours)?.map((neighbour) => neighbour.id);

    test('everybody keeps their place, and newcomers go to the end', () {
      expect(update([newNeighbour('b')]), ['b']);
      expect(update([newNeighbour('a'), newNeighbour('b', name: 'Bedroom')]), ['b', 'a']);
      expect(update([newNeighbour('a')]), ['a']);
      expect(update([newNeighbour('b'), newNeighbour('a')]), ['a', 'b']);
    });

    test('says at first that there is nobody, and after that only what is new', () {
      expect(update([]), isEmpty);
      expect(update([]), isNull);
      expect(update([newNeighbour('a')]), ['a']);
      expect(update([newNeighbour('a')]), isNull);
      expect(update([newNeighbour('a', address: '192.168.1.99')]), ['a']);
    });

    test('has one that is heard twice only once', () {
      expect(sut.update([newNeighbour('a'), newNeighbour('a', address: '10.0.0.4')]), [newNeighbour('a')]);
    });
  });
}
