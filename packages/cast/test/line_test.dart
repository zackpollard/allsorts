import 'dart:async';
import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:test/test.dart';

import '../../core/test/fake_time.dart';
import 'fake_channel.dart';

void main() {
  late FakeTime time;
  late FakeChannel channel;
  late CastLine sut;

  setUp(() async {
    time = FakeTime();
    channel = FakeChannel();
    sut = await time.run(() async => CastLine(channel));
  });

  Future<Json> ask(String type) => time.run(() => sut.ask(deviceNamespace, to: castDevice, question: {'type': type}));

  Matcher isOver(LineEnd end) => throwsA(isA<CastLineOver>().having((error) => error.end, 'end', end));

  test('begins with a greeting, under a name that no other line has', () {
    expect(channel.said, ['CONNECT']);
    expect(channel.sent.single.target, castDevice);
    expect(channel.sent.single.source, isNot(CastLine(FakeChannel()).name));
  });

  group('signs of life', () {
    test('are given every five seconds, for as long as the device says something', () async {
      for (var i = 0; i < 10; i++) {
        await time.pass(pulseInterval);
        channel.say({'type': 'PONG'}, namespace: heartbeatNamespace);
        await time.settle();
      }

      expect(channel.said.skip(1), List.filled(10, 'PING'));
      expect(channel.isCut, isFalse);
    });

    test('are answered', () async {
      channel.say({'type': 'PING'}, namespace: heartbeatNamespace);
      await time.settle();

      expect(channel.said.last, 'PONG');
      expect(channel.sent.last.target, castDevice);
    });

    test('are nothing that anyone else hears of', () async {
      final heard = <CastMessage>[];
      sut.heard.listen(heard.add);

      channel.say({'type': 'PING'}, namespace: heartbeatNamespace);
      channel.say({'type': 'PONG'}, namespace: heartbeatNamespace);
      await time.settle();

      expect(heard, isEmpty);
    });

    test('end the line when the device stays silent', () async {
      await time.pass(pulseInterval * pulsesInVain);
      expect(channel.isCut, isFalse);

      await time.pass(pulseInterval);

      expect(await sut.ended, LineEnd.silent);
      expect(channel.isCut, isTrue);
    });
  });

  group('ask', () {
    test('gives each question its own answer, whichever comes first', () async {
      final first = ask('GET_STATUS');
      final firstNumber = channel.number;
      final second = ask('LAUNCH');
      final secondNumber = channel.number;

      channel.say({'type': 'RECEIVER_STATUS', 'requestId': 0});
      channel.say({'type': 'LAUNCH_ERROR', 'requestId': secondNumber});
      channel.say({'type': 'RECEIVER_STATUS', 'requestId': firstNumber});

      expect((await first)['type'], 'RECEIVER_STATUS');
      expect((await second)['type'], 'LAUNCH_ERROR');
    });

    test('answers after everyone who listens has heard it', () async {
      final heard = <Object?>[];
      sut.heard.listen((message) => heard.add(message.words!['type']));
      final answer = ask('PAUSE').then((_) => [...heard]);

      channel.say({'type': 'MEDIA_STATUS', 'requestId': channel.number});

      expect(await answer, ['MEDIA_STATUS']);
    });

    test('gives up on an answer that does not come, and takes no harm when it comes late', () async {
      final answer = expectLater(ask('LAUNCH'), throwsA(isA<CastUnanswered>()));
      final number = channel.number;
      for (var passed = Duration.zero; passed < answerLimit; passed += pulseInterval) {
        channel.say({'type': 'PONG'}, namespace: heartbeatNamespace);
        await time.pass(pulseInterval);
      }
      await answer;

      channel.say({'type': 'RECEIVER_STATUS', 'requestId': number});
      await time.settle();

      expect(channel.isCut, isFalse);
    });

    test('fails at once when the line ends, and for good', () async {
      final answer = expectLater(ask('LAUNCH'), isOver(LineEnd.closed));
      channel.hangUp();

      await answer;
      final sent = channel.sent.length;
      await expectLater(ask('LAUNCH'), isOver(LineEnd.closed));
      expect(channel.sent, hasLength(sent));
    });

    test('says so when a question is too long, and the line goes on', () async {
      final long = sut.ask(deviceNamespace, to: castDevice, question: {'type': 'x' * longestMessage});

      await expectLater(long, throwsArgumentError);
      expect(channel.isCut, isFalse);
    });
  });

  group('next', () {
    Future<String> wait() => time.run(() => sut.next('a page', (message) => message.words?['page'] as String?));

    test('passes over everything else', () async {
      final page = wait();
      channel.say({'type': 'RECEIVER_STATUS'});
      channel.say({'page': 'first'});
      channel.say({'page': 'second'});

      expect(await page, 'first');
    });

    test('does not wait for ever', () async {
      final page = expectLater(wait(), throwsA(isA<CastUnanswered>()));

      await time.pass(answerLimit);
      await page;
    });

    test('fails when the line ends, and when it is over already', () async {
      final page = expectLater(wait(), isOver(LineEnd.left));
      sut.cut();

      await page;
      await expectLater(wait(), isOver(LineEnd.left));
    });
  });

  group('ends', () {
    Future<LineEnd> bring(List<int> data) {
      channel.bring(data);
      return sut.ended;
    }

    test('when something comes that nobody can read', () async {
      expect(await bring([0, 0, 0, 1, 0xff]), LineEnd.damaged);
      expect(channel.isCut, isTrue);
    });

    test('when a message is longer than any may be, without waiting for the rest', () async {
      expect(await bring((Uint8List(4)..buffer.asByteData().setUint32(0, longestMessage + 1))), LineEnd.damaged);
    });

    for (final isBroken in [true, false]) {
      test('when the device hangs up, ${isBroken ? 'with an error' : 'properly'}', () async {
        channel.hangUp(isBroken: isBroken);

        expect(await sut.ended, LineEnd.closed);
      });
    }

    test('when the device says goodbye, but not when only a page does', () async {
      final goodbye = sut.next('a goodbye', (message) => message.words?['type'] == 'CLOSE' ? message.source : null);
      channel.say({'type': 'CLOSE'}, namespace: connectionNamespace, source: 'page');
      expect(await goodbye, 'page');
      expect(channel.isCut, isFalse);

      channel.say({'type': 'CLOSE'}, namespace: connectionNamespace);

      expect(await sut.ended, LineEnd.closed);
    });

    test('without a goodbye when we cut it, and says nothing any more', () async {
      final everything = sut.heard.toList();
      sut
        ..cut()
        ..cut()
        ..say(deviceNamespace, to: castDevice, words: {'type': 'STOP'});
      channel.say({'type': 'RECEIVER_STATUS'});
      await time.pass(pulseInterval * 5);

      expect(channel.said, ['CONNECT']);
      expect(await sut.ended, LineEnd.left);
      expect(await everything, isEmpty);
    });
  });
}
