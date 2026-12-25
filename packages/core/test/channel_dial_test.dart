import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'live_tv_context.dart';

void main() {
  late List<String?> found;
  late LiveTvContext ctx;

  void open(ChannelDial sut, String first) => unawaited(sut.open(first).then((channel) => found.add(channel?.name)));

  /// Channels are named by their numbers.
  Future<ChannelDial> typing(List<String> numbers, String text, {Object? answer}) async {
    ctx = LiveTvContext(
      answers: {
        'GET /LiveTv/Channels':
            answer ??
            {
              'Items': [
                for (final (index, number) in numbers.indexed)
                  {'Id': 'c$index', 'Name': number, 'ChannelNumber': number, 'Type': 'TvChannel'},
              ],
            },
      },
    );
    final sut = ChannelDial(liveTv: ctx.liveTv, logger: ctx.logger);
    found = [];
    open(sut, text[0]);
    text.substring(1).split('').forEach(sut.type);
    await pumpEventQueue();
    return sut;
  }

  group('goes at once', () {
    for (final (name, numbers, text, expected) in [
      ('when no longer number can follow', ['5', '51', '7'], '51', '51'),
      ('with leading zeros', ['5', '7'], '005', '5'),
      ('when the channel has leading zeros', ['0042', '7'], '42', '0042'),
      ('to a number with a dot', ['10', '10.2'], '10-2', '10.2'),
      ('to a number with a dash typed without one', ['10-1', '10-2'], '102', '10-2'),
      ('to a number with words after it', ['7 HD', '8'], '7', '7 HD'),
    ]) {
      test(name, () async {
        await typing(numbers, text);

        expect(found, [expected]);
      });
    }
  });

  test('waits for more while a longer number can follow', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5', '51'], '5');
      expect(found, isEmpty);
      expect(sut.state.value!.channel!.name, '5');

      await timers.elapse(dialPause);

      expect(found, ['5']);
      expect((sut.isOpen, sut.state.value), (false, null));
    });
  });

  group('for someone who needs longer for the next digit', () {
    Future<ChannelDial> typingSlowly(List<String> numbers, String first) async {
      final sut = await typing(numbers, '9');
      sut.cancel();
      await pumpEventQueue();
      found.clear();
      unawaited(sut.open(first, goesByItself: false).then((channel) => found.add(channel?.name)));
      await pumpEventQueue();
      return sut;
    }

    test('waits as long as it takes', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typingSlowly(['1', '12', '9'], '1');

        await timers.elapse(dialPause * 10);
        expect(found, isEmpty);
        expect(sut.state.value!.channel!.name, '1');
        sut.type('2');
        await pumpEventQueue();

        expect(found, ['12']);
      });
    });

    test('goes there when told to', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typingSlowly(['1', '12', '9'], '1');

        sut.confirm();
        await pumpEventQueue();

        expect(found, ['1']);
      });
    });

    test('leaves a wrong number there until the next digit', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typingSlowly(['1', '12', '9'], '5');
        await timers.elapse(dialPause * 10);
        expect((sut.isOpen, sut.state.value!.isUnknown), (true, true));

        sut.type('9');
        await pumpEventQueue();

        expect(found, ['9']);
      });
    });

    test('goes by itself again the next time', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typingSlowly(['1', '12', '9'], '1');
        open(sut, '1');
        await timers.elapse(dialPause);

        expect(found, [null, '1']);
      });
    });
  });

  test('waits for the end of a number after its dash', () async {
    final sut = await typing(['10', '10-2'], '10-');

    expect(found, isEmpty);
    sut.type('2');
    await pumpEventQueue();

    expect(found, ['10-2']);
  });

  test('goes when confirmed', () async {
    final sut = await typing(['5', '51'], '5');

    sut.confirm();
    await pumpEventQueue();

    expect(found, ['5']);
  });

  test('offers a choice when several channels fit, with the exact one first', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['10-2', '102', '7'], '102');
      expect(sut.state.value!.matches!.map((channel) => channel.name), ['102', '10-2']);

      sut.move(1);
      await timers.elapse(dialPause);

      expect(found, ['10-2']);
    });
  });

  group('a number that only others begin with', () {
    test('offers those, and goes to the first by itself', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typing(['10-1', '10-2', '101', '9'], '10');
        expect(sut.state.value!.matches!.map((channel) => channel.name), ['10-1', '10-2']);
        expect(found, isEmpty);

        await timers.elapse(dialPause);

        expect(found, ['10-1']);
      });
    });

    test('offers nothing below a number that a channel has', () async {
      final sut = await typing(['10', '10-1', '10-2'], '10');

      expect(sut.state.value!.matches!.map((channel) => channel.name), ['10']);
    });

    for (final (name, numbers) in [
      ('also when nobody has the number before it', ['10-1', '10-2', '101', '9']),
      ('and not the one before it', ['10', '10-1', '10-2', '101']),
    ]) {
      test('offers those after the dash, $name', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final sut = await typing(numbers, '10-');
          expect(sut.state.value!.matches!.map((channel) => channel.name), ['10-1', '10-2']);

          await timers.elapse(dialPause);

          expect(found, ['10-1']);
        });
      });
    }

    test('says so when nothing is below it', () async {
      final sut = await typing(['10', '11'], '10-');

      expect(sut.state.value!.isUnknown, isTrue);
    });

    test('offers nothing after its first digit', () async {
      final sut = await typing(['10-1', '10-2'], '1');

      expect(sut.state.value!.matches, isEmpty);
    });
  });

  test('says when there is no such channel, also of a number that goes on after that', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['7', '70'], '77');
      expect(sut.state.value!.isUnknown, isTrue);
      sut.type('7');
      await pumpEventQueue();
      expect((sut.state.value!.text, sut.state.value!.isUnknown), ('777', true));

      await timers.elapse(dialPause);

      expect(found, [null]);
    });
  });

  test('begins a number after a dash that was typed too early', () async {
    final sut = await typing(['1', '10-2'], '-');
    '10-2'.split('').forEach(sut.type);
    await pumpEventQueue();

    expect(found, ['10-2']);
  });

  test('lets someone start over who has seen that there is no such channel', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5', '7'], '9');
      expect(sut.state.value!.isUnknown, isTrue);
      expect(found, isEmpty);

      await timers.elapse(dialRow);
      sut.type('7');
      await pumpEventQueue();

      expect(found, ['7']);
    });
  });

  test('puts a wrong number away after a while', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      await typing(['5', '7'], '9');

      await timers.elapse(dialPause);

      expect(found, [null]);
    });
  });

  group('erase', () {
    test('takes back the last digit', () async {
      final sut = await typing(['5', '51', '517'], '51');

      sut.erase();

      expect((sut.state.value!.text, sut.state.value!.channel?.name), ('5', '5'));
      expect(found, isEmpty);
    });

    for (final (name, text) in [('the only digit is taken back', '5'), ('the number was wrong', '98')]) {
      test('starts over when $name', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final sut = await typing(['5', '51'], text);

          sut.erase();
          await pumpEventQueue();

          expect((sut.isOpen, sut.state.value), (false, null));
          expect(found, [null]);
        });
      });
    }
  });

  test('stops when cancelled', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5', '51'], '5');

      sut.cancel();
      await timers.elapse(dialPause);

      expect(found, [null]);
    });
  });

  test('remembers what was confirmed until the channels are known', () async {
    final answer = Completer<Object?>();
    final sut = await typing(const [], '5', answer: answer);
    sut.confirm();
    expect((sut.state.value!.text, sut.state.value!.matches), ('5', null));

    answer.complete({
      'Items': [newChannel(5), newChannel(51)],
    });
    await pumpEventQueue();

    expect(found, ['Channel 5']);
  });

  group('when the server does not answer', () {
    test('says so for a while', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typing(const [], '5', answer: const ServerUnreachable('down'));
        expect(sut.state.value!.failure, isA<ServerUnreachable>());
        expect(found, isEmpty);

        await timers.elapse(dialPause);

        expect(found, [null]);
        expect(sut.isOpen, isFalse);
      });
    });

    test('asks again for another number', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typing(const [], '5', answer: const ServerUnreachable('down'));
        ctx.server.answers['GET /LiveTv/Channels'] = {
          'Items': [newChannel(5), newChannel(7)],
        };

        sut.type('7');
        await pumpEventQueue();

        expect(found, ['Channel 7']);
      });
    });

    test('goes by the numbers it had', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final sut = await typing(['5', '51'], '51');
        found.clear();
        ctx.now = ctx.now.add(guideLifetime);
        ctx.server.answers['GET /LiveTv/Channels'] = const ServerUnreachable('down');

        open(sut, '5');
        await timers.elapse(dialPause);

        expect(found, ['5']);
      });
    });
  });

  test('finds a channel that is new since the numbers were loaded', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5'], '5');
      found.clear();
      ctx.now = ctx.now.add(guideLifetime);
      ctx.server.answers['GET /LiveTv/Channels'] = {
        'Items': [newChannel(5), newChannel(7)],
      };

      open(sut, '7');
      expect(sut.state.value!.isUnknown, isTrue);
      await pumpEventQueue();

      expect(found, ['Channel 7']);
    });
  });
}
