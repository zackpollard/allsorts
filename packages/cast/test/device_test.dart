import 'dart:async';
import 'dart:io';

import 'package:cast/cast.dart';
import 'package:cast/io.dart';
import 'package:test/test.dart';

import 'hex.dart';
import 'pretended_device.dart';

/// Answers whoever says something with the same, and with how much it heard so far.
class _Counter extends PretendedPage {
  _Counter() : super('Counter');

  int _heard = 0;

  @override
  void hear(String sender, String namespace, Json words) => say(namespace, {...words, 'heard': ++_heard}, to: sender);
}

const _namespace = 'urn:x-cast:test';
const _pages = {'COUNTER': _Counter.new, 'OTHER': _Counter.new};

void main() {
  late PretendedDevice device;
  late CastDevice sut;

  Future<CastDevice> open() async {
    final line = await openCastLine(InternetAddress.loopbackIPv4, port: device.port);
    addTearDown(line.cut);
    return CastDevice(line);
  }

  setUp(() async {
    device = await PretendedDevice.start(pages: _pages);
    addTearDown(device.stop);
    sut = await open();
  });

  Future<Object?> count(CastDevice sender, CastPage page) {
    final answer = sender.line.next('a count', (message) => message.words?['heard']);
    sender.line.say(_namespace, to: page.address, words: const {});
    return answer;
  }

  Matcher refuses(String reason) => throwsA(isA<CastRefused>().having((error) => error.reason, 'reason', reason));

  test('says what is on, and how loud it is', () async {
    final status = await sut.getStatus();

    expect(status.pages!.single.isIdleScreen, isTrue);
    expect((status.volume!.level, status.volume!.isMuted, status.volume!.isFixed), (0.5, false, false));
    expect(status.isStandby, isFalse);
  });

  group('launch', () {
    test('waits until the page is there, and speaks with it', () async {
      final page = await sut.launch('COUNTER');

      expect((page.name, page.isIdleScreen), ('Counter', false));
      expect(await count(sut, page), 1);
    });

    test('says why the device does not want to', () async {
      await expectLater(sut.launch('NOBODY'), refuses('LAUNCH_ERROR NOT_FOUND'));
    });
  });

  group('join', () {
    test('finds what plays on after the line was cut, and starts nothing', () async {
      final page = await sut.launch('COUNTER');
      await count(sut, page);
      device.cutLines();
      expect(await sut.line.ended, LineEnd.closed);

      final again = await open();
      final joined = await again.join('COUNTER');

      expect(joined!.session, page.session);
      expect(await count(again, joined), 2);
    });

    test('finds nothing when another page is on', () async {
      await count(sut, await sut.launch('OTHER'));
      device.asked.clear();

      expect(await sut.join('COUNTER'), isNull);
      expect([for (final message in device.asked) message.words!['type']], ['GET_STATUS']);
    });
  });

  group('stop', () {
    test('frees the device', () async {
      final page = await sut.launch('COUNTER');

      expect((await sut.stop(page)).find('COUNTER'), isNull);
      expect(device.page, isNull);
    });

    test('has the device refuse the next page for a moment', () async {
      await sut.stop(await sut.launch('COUNTER'));

      await expectLater(sut.launch('COUNTER'), refuses('LAUNCH_ERROR SYSTEM_ERROR'));
    });

    test('leaves alone what somebody else put on meanwhile', () async {
      final page = await sut.launch('COUNTER');
      await (await open()).launch('OTHER');

      await expectLater(sut.stop(page), refuses('INVALID_REQUEST INVALID_SESSION_ID'));
      expect(device.page, isNotNull);
    });
  });

  test('changes how loud it is, and learns when somebody else does', () async {
    final other = await open();
    await other.getStatus();
    final told = other.statuses.map((status) => status.volume!).take(2).toList();

    expect((await sut.setVolume(0.2)).volume!.level, 0.2);
    expect((await sut.setMuted(isMuted: true)).volume!.isMuted, isTrue);

    expect([for (final volume in await told) (volume.level, volume.isMuted)], [(0.2, false), (0.2, true)]);
  });

  test('learns that its page is gone', () async {
    final page = await sut.launch('COUNTER');
    await count(sut, page);
    final goodbye = sut.line.next('a goodbye', (message) => message.words?['type'] == 'CLOSE' ? message.source : null);
    final status = sut.statuses.first;

    device.leavePage();

    expect(await goodbye, page.address);
    expect((await status).find('COUNTER'), isNull);
  });

  group('askForProof', () {
    test('gives what the device signed, and what for', () async {
      device.proof = hex('12130a097369676e61747572651206646576696365');

      final proof = await sut.askForProof();

      expect(proof.signature, 'signature'.codeUnits);
      expect(proof.signed, sut.line.certificate);
      expect(proof.question, hasLength(proofQuestionBytes));
      expect(proof.question, isNot((await sut.askForProof()).question));
    });

    test('says when there is none', () async {
      device.proof = hex('1a020801');

      await expectLater(sut.askForProof(), refuses('No proof, error 1'));
    });
  });

  group('a device that does not keep to anything', () {
    test('ends the line and nothing else', () async {
      await sut.getStatus();
      final asked = sut.line.ask(_namespace, to: 'nobody', question: {'type': 'ANYTHING'});
      device.bring([0xff, 0xff, 0xff, 0xff]);

      await expectLater(asked, throwsA(isA<CastLineOver>()));
      expect(await sut.line.ended, LineEnd.damaged);
    });

    test('can hang up in the middle of what we write', () async {
      final page = await sut.launch('COUNTER');
      final long = {'text': 'x' * 60000};
      Timer(const Duration(milliseconds: 5), device.cutLines);

      while (!await Future.any([sut.line.ended.then((_) => true), Future<bool>.delayed(Duration.zero, () => false)])) {
        sut.line.say(_namespace, to: page.address, words: long);
      }
      sut.line.say(_namespace, to: page.address, words: long);

      expect(await sut.line.ended, LineEnd.closed);
    });
  });

  test('takes many of the longest messages at once, and says as many', () async {
    final page = await sut.launch('COUNTER');
    final long = {'text': 'x' * 60000};
    final answers = sut.line.heard
        .where((message) => message.namespace == _namespace)
        .map((message) => (message.words!['heard'], (message.words!['text']! as String).length))
        .take(50)
        .toList();

    for (var i = 0; i < 50; i++) {
      sut.line.say(_namespace, to: page.address, words: long);
    }

    expect(await answers, [for (var i = 1; i <= 50; i++) (i, 60000)]);
  });

  test('hangs up on whoever gives no sign of life', () async {
    final strict = await PretendedDevice.start(patience: const Duration(milliseconds: 50));
    addTearDown(strict.stop);
    final line = await openCastLine(InternetAddress.loopbackIPv4, port: strict.port);

    expect(await line.ended, LineEnd.closed);
  });

  group('openCastLine', () {
    test('says when nobody is there', () async {
      final port = device.port;
      await device.stop();

      await expectLater(openCastLine(InternetAddress.loopbackIPv4, port: port), throwsA(isA<CastUnreachable>()));
    });

    for (final isSilent in [true, false]) {
      test(
        'gives up on someone who ${isSilent ? 'says nothing' : 'speaks without encryption'}, and hangs up',
        () async {
          final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(server.close);
          final isLeft = Completer<void>();
          server.listen((socket) {
            // Whoever is hung up on in the middle of a word finds that out here as well.
            socket.done.ignore();
            socket.listen(
              (_) => isSilent ? null : socket.write('HTTP/1.1 400 Bad Request\r\n\r\n'),
              onError: (_) {},
              onDone: isLeft.complete,
            );
          });

          await expectLater(
            openCastLine(InternetAddress.loopbackIPv4, port: server.port, limit: const Duration(milliseconds: 200)),
            throwsA(isA<CastUnreachable>()),
          );
          await isLeft.future.timeout(const Duration(seconds: 5));
        },
      );
    }
  });
}
