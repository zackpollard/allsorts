/// Walks through a pretended Chromecast and a pretended server on this PC. tool/check.sh runs it with the packages of
/// packages/core.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cast/cast.dart';
import 'package:cast/io.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/io.dart';
import 'package:test/test.dart';

import '../../packages/cast/test/pretended_device.dart';
import '../../packages/cast/test/pretended_jellyfin_page.dart';
import '../../packages/core/test/page_server.dart';
import 'cast_try.dart';
import 'cast_try/android_tv.dart';
import 'cast_try/pace.dart';
import 'cast_try/pretended_proof.dart';
import 'cast_try/pretended_server.dart';
import 'cast_try/stage.dart';
import 'cast_try/walk.dart';

const _unseen = {'PlaybackPositionTicks': 0, 'Played': false};

/// The servers are at 127.0.0.1, where nobody finds them who takes the address of the device for the one of this PC.
final _address = InternetAddress('127.0.0.2');

/// Films run this much faster than their time.
const _speed = 10;
const _pace = Pace(
  rest: Duration(milliseconds: 20),
  away: Duration(seconds: 1),
  watch: Duration(milliseconds: 200),
  settle: Duration(milliseconds: 20),
  moving: Duration(seconds: 3),
  step: Duration(seconds: 10),
);

/// For long walks, also on a PC that has much else to do.
const _patient = Pace(
  rest: Duration(milliseconds: 20),
  away: Duration(seconds: 1),
  watch: Duration(milliseconds: 200),
  settle: Duration(milliseconds: 20),
  moving: Duration(seconds: 10),
  step: Duration(seconds: 40),
  second: Duration(milliseconds: 50),
);

/// What the trials have asked for. Without `dead`, as the app believes in a silent line for ten seconds and more.
const later = ['choices', 'leaving', 'cuts', 'hdr', 'halts', 'over', 'return', 'patch'];

/// For what is going to hang, in a [step] or in a question before that ends.
Pace _hurry({required int step}) => Pace(
  rest: Duration.zero,
  watch: const Duration(milliseconds: 200),
  settle: const Duration(milliseconds: 20),
  moving: const Duration(seconds: 2),
  step: Duration(seconds: step),
);

final _titles = [
  newTitle('mp4', container: 'mov,mp4,m4a'),
  newTitle('aac'),
  newTitle('ac3', sounds: ['ac3']),
  newTitle('hdr', video: 'hevc', range: 'HDR10', sounds: ['eac3']),
  newTitle('dts', sounds: ['dts']),
  newTitle('tracks', video: 'vp9', sounds: ['aac', 'ac3'], subtitles: ['subrip', 'PGSSUB']),
  newTitle('long', video: 'av1', length: const Duration(minutes: 90)),
  for (var i = 1; i < 4; i++) newTitle('episode $i', type: 'Episode', group: 'season', video: 'vp8'),
  for (var i = 1; i < 4; i++) newTitle('song $i', type: 'Audio', group: 'album'),
];

/// As much of android.sh as a walk asks for. Writes down what it was told, and says what is on the screen.
const _android = r"""#!/usr/bin/env bash
here=$(dirname "$0")
echo "$*" >>"$here/told"
case "$2 $3" in
  shot*) echo picture >"$3" ;;
  start*) sleep 0.1; echo our.app >"$here/front" ;;
  stop*) echo the.home >"$here/front" ;;
  *"dumpsys power"*) echo mWakefulness=Asleep ;;
  *"dumpsys window"*) echo "mCurrentFocus=Window{1 u0 $(cat "$here/front")/some.Page}" ;;
  *resolve-activity*) echo the.home/some.Page ;;
  *"pm path"*) echo package:/some/where ;;
esac
""";

void main() {
  late Directory scratch;
  late PretendedDevice device;
  late PretendedServer server;
  late IoTransport transport;
  late PretendedJellyfinPage Function() newPage;
  final told = <String>[];

  /// It hears nothing until it [wakes], and with [isSlow] no film ever comes.
  PretendedJellyfinPage makePage({Duration wakes = Duration.zero, bool isSlow = false}) => PretendedJellyfinPage(
    open: ({required address, required token, required name}) =>
        PageServer(address: address, token: token, name: name, transport: transport),
    speed: _speed,
    wakes: wakes,
    takes: (_) => Duration(milliseconds: isSlow ? 60000 : 900),
  );

  Future<void> startServer(List<Json> titles, {String address = '127.0.0.1'}) async {
    server = await PretendedServer.start(titles, address: address);
    addTearDown(server.stop);
    File('${scratch.path}/server.json')
        .writeAsStringSync(jsonEncode({'url': server.address, 'username': 'someone', 'password': 'something'}));
  }

  setUp(() async {
    told.clear();
    scratch = Directory.systemTemp.createTempSync('cast-try');
    addTearDown(() => scratch.deleteSync(recursive: true));
    await startServer(_titles);
    transport = IoTransport();
    addTearDown(transport.close);
    newPage = makePage;
    device = await PretendedDevice.start(
      address: _address,
      pages: {
        googlePage: () => PretendedGooglePage(speed: _speed),
        jellyfinCastPage: () => newPage(),
      },
    );
    device.proof = pretendedProof;
    addTearDown(device.stop);
  });

  Walk newWalk({List<String> only = const ['films'], List<String>? servers, AndroidTv? android, Pace pace = _pace}) =>
      Walk(
        address: _address,
        port: device.port,
        folder: Directory('${scratch.path}/found'),
        servers: servers ?? [scratch.path],
        only: only,
        pace: pace,
        android: android,
        tell: told.add,
      );

  String readTable() => File('${scratch.path}/found/table.md').readAsStringSync();

  /// The cells of every line of the table.
  List<List<String>> readRows() => [
    for (final line in readTable().split('\n').where((line) => line.startsWith('| ')).skip(2))
      line.split(' | ').map((cell) => cell.replaceAll('|', '').trim()).toList(),
  ];

  /// What the device was told besides being asked how it is.
  List<Object?> readOrders() => [
    for (final message in device.asked)
      if (message.namespace == deviceNamespace && message.words?['type'] != 'GET_STATUS') message.words?['type'],
  ];

  void onceItMoves(void Function(PretendedPlayer page) act) {
    final timer = Timer.periodic(const Duration(milliseconds: 5), (timer) {
      if (device.page case final PretendedPlayer page when page.state == 'PLAYING') {
        timer.cancel();
        // The walk has to have seen it move.
        Timer(const Duration(milliseconds: 50), () => act(page));
      }
    });
    addTearDown(timer.cancel);
  }

  Future<bool> walkUntilItMoves(Walk walk, void Function(PretendedPlayer page) act) {
    onceItMoves(act);
    return walk.run();
  }

  test('goes through everything, and leaves the device and the server as they were', () async {
    newPage = () => makePage(wakes: const Duration(seconds: 5));
    device
      ..level = 0.3
      ..isMuted = true;
    final before = {'PlaybackPositionTicks': 5, 'Played': true, 'LastPlayedDate': '2026-12-01T00:00:00Z'};
    server.places['aac'] = {...before};

    final first = parts.where((part) => part != 'dead' && !later.contains(part)).toList();
    expect(
      await newWalk(only: first, pace: _patient).run(),
      isTrue,
      reason: '$told',
    );

    final rows = readRows();
    expect(rows, hasLength(26));
    expect([for (final row in rows.take(rows.length - 1)) row[1]], everyElement('ok'));
    expect(rows.last[1], 'not tried: only with --android');
    // It signed that, and nobody at Google vouches for it.
    expect(rows[1][2], allOf(startsWith('to us it is unknown; '), contains('Verified OK')));
    expect(rows[5][2], contains('from 10:'));
    expect((device.page, device.level, device.isMuted), (null, 0.3, true));
    expect(server.places.remove('aac'), before);
    expect(server.places.values, everyElement(_unseen));
    expect(server.tokens, isEmpty);
  });

  test('goes through what takes longer, with a page that the app ends and puts there again', () async {
    expect(
      await newWalk(only: later, pace: _patient).run(),
      isTrue,
      reason: '$told',
    );

    final rows = readRows();
    expect(rows, hasLength(23));
    expect([
      for (final row in rows)
        if (row[1] != 'ok') row,
    ], isEmpty);
    expect(device.page, isNull);
    expect(server.tokens, isEmpty);
    expect(server.places.values, everyElement(_unseen));
  });

  test('writes no token down', () async {
    await newWalk(only: ['google', 'films']).run();

    final files = Directory('${scratch.path}/found').listSync().whereType<File>();
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(latin1.decode(file.readAsBytesSync()), isNot(contains('a-secret-token')), reason: file.path);
    }
    expect(File('${scratch.path}/found/said.txt').readAsStringSync(), contains('(token)'));
  });

  test('goes on with a new page after a film that does not play', () async {
    newPage = () => makePage(isSlow: true);
    // Otherwise the page is asked for twice when that is quick.
    device.rest = Duration.zero;

    const pace = Pace(rest: Duration.zero, settle: Duration.zero, moving: Duration(seconds: 2));

    expect(await newWalk(pace: pace).run(), isTrue);

    expect([for (final row in readRows()) row[1]], everyElement(startsWith('failed: ')));
    expect(readOrders(), [
      for (var film = 0; film < 8; film++) ...['LAUNCH', 'STOP'],
    ]);
  });

  test('goes on after the device hung up, as the app comes back by itself', () async {
    expect(await walkUntilItMoves(newWalk(), (_) => device.cutLines()), isTrue);

    expect([for (final row in readRows()) row[1]], everyElement('ok'));
    expect(device.page, isNull);
  });

  test('ends by itself when the device hangs, and says what it could not do', () async {
    final watch = Stopwatch()..start();
    expect(await walkUntilItMoves(newWalk(pace: _hurry(step: 30)), (_) => device.isStuck = true), isFalse);

    expect(watch.elapsed, lessThan(const Duration(seconds: 25)));
    expect(readRows().single[1], startsWith('failed: No answer'));
    expect(readTable(), contains('**Stopped before its end.** The device does not answer any more'));
    expect(readTable(), contains('**See for yourself whether** the page is gone, it is as loud as before'));
    expect(server.tokens, isEmpty);
  });

  test('ends by itself when a step hangs', () async {
    expect(await walkUntilItMoves(newWalk(pace: _hurry(step: 5)), (_) => server.isStuck = true), isFalse);

    expect(readRows().single[1], 'hung');
    expect(readTable(), contains('**See for yourself whether** the server at'));
    expect(device.page, isNull);
  });

  test('turns it back when the device cannot be muted', () async {
    device.refuses = (words) => words['volume'] is Json && (words['volume']! as Json).containsKey('muted');

    expect(await newWalk(only: ['line', 'google']).run(), isTrue);

    final [_, _, loud, film] = readRows();
    expect(loud[1], startsWith('failed: Refused'));
    expect(film[1], 'ok');
    expect((device.level, device.isMuted), (0.5, false));
    expect(readTable(), contains('it is as loud as before'));
    expect(readTable(), isNot(contains('See for yourself')));
  });

  for (final isUsed in [false, true]) {
    test('says when it stays louder or quieter${isUsed ? ', also to whoever takes the device then' : ''}', () async {
      device.steps = 7;
      if (isUsed) {
        onceItMoves((page) => page.change('PAUSED'));
      }

      expect(await newWalk(only: ['line', 'google']).run(), !isUsed);

      final [_, _, loud, film] = readRows();
      expect(loud[1], 'failed: It does not get back to how loud it was');
      expect(film[1], isUsed ? startsWith('stopped: ') : 'ok');
      expect(readTable(), contains('**See for yourself whether** it is as loud as before'));
    });
  }

  test('ends when nobody is there', () async {
    final walk = newWalk();
    await device.stop();

    expect(await walk.run(), isFalse);

    expect(readTable(), contains('Nobody answers at 127.0.0.2'));
  });

  test('ends when it is told to, and still leaves everything as it was', () async {
    device.level = 0.7;
    final walk = newWalk(only: ['line', 'films']);

    expect(await walkUntilItMoves(walk, (_) => walk.stop('Told to')), isFalse);

    expect(readTable(), contains('**Stopped before its end.** Told to'));
    expect(readRows().last[1], 'stopped: Told to');
    expect((device.page, device.level), (null, 0.7));
    expect(server.places.values, everyElement(_unseen));
    expect(server.tokens, isEmpty);
  });

  test('takes a page along that was still on its way when it was told to end', () async {
    device.delay = const Duration(milliseconds: 300);
    final walk = newWalk();
    final timer = Timer.periodic(const Duration(milliseconds: 5), (timer) {
      if (readOrders().contains('LAUNCH')) {
        timer.cancel();
        walk.stop('Told to');
      }
    });
    addTearDown(timer.cancel);

    expect(await walk.run(), isFalse);

    expect(readOrders(), ['LAUNCH', 'STOP']);
    expect(device.page, isNull);
  });

  group('as a command', () {
    late Directory made;

    // Once for all of them, as it takes a while.
    setUpAll(() async {
      made = Directory.systemTemp.createTempSync('cast-try-command');
      final result = await Process.run(Platform.resolvedExecutable, [
        ...['compile', 'kernel', '--packages=.dart_tool/package_config.json', '-o', '${made.path}/cast_try.dill'],
        '../../tool/device/cast_try.dart',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    });
    tearDownAll(() => made.deleteSync(recursive: true));

    Future<Process> start() async {
      final command = await Process.start(Platform.resolvedExecutable, [
        '${made.path}/cast_try.dill',
        ...[_address.address, '${scratch.path}/found', scratch.path],
        ...['--only', 'films', '--port', '${device.port}'],
      ]);
      addTearDown(() => command.kill(ProcessSignal.sigkill));
      return command;
    }

    test('ends when somebody presses Ctrl-C', () async {
      final command = await start();
      onceItMoves((_) => command.kill(ProcessSignal.sigint));

      expect(await command.exitCode, 1);

      expect(readTable(), contains('**Stopped before its end.** Told to'));
      expect(device.page, isNull);
      expect(server.tokens, isEmpty);
    });

    test('ends when it cannot write anything down', () async {
      File('${scratch.path}/found').writeAsStringSync('not a folder');
      final command = await start();
      final trouble = command.stderr.transform(utf8.decoder).join();

      expect(await command.exitCode.timeout(const Duration(seconds: 40)), 1);

      expect(await trouble, contains('${scratch.path}/found'));
      expect(device.asked, isEmpty);
    });
  });

  group('somebody uses the device', () {
    test('already, so nothing is changed', () async {
      final line = await openCastLine(_address, port: device.port);
      addTearDown(line.cut);
      await CastDevice(line).launch(googlePage);
      device.asked.clear();

      expect(await newWalk(only: parts).run(), isFalse);

      expect(readTable(), contains('Google player is on the device, so that is left alone'));
      expect(readOrders(), isEmpty);
      expect(device.page, isNotNull);
    });

    for (final (what, act) in <(String, void Function(PretendedDevice, PretendedPlayer))>[
      ('and goes home', (device, _) => device.leavePage()),
      ('and pauses', (_, page) => page.change('PAUSED')),
      ('and makes it louder', (device, _) => device.turn(0.9)),
    ]) {
      test('$what, so the walk ends', () async {
        expect(await walkUntilItMoves(newWalk(), (page) => act(device, page)), isFalse);

        expect(readRows(), hasLength(1));
        expect(readRows().single[1], startsWith('stopped: '));
        expect(device.page, isNull);
        expect(readOrders().where((order) => order == 'SET_VOLUME'), isEmpty);
      });
    }
  });

  test('says what there is nothing for', () async {
    await startServer([]);

    expect(await newWalk(only: ['google', 'films', 'tracks', 'away']).run(), isTrue);

    expect([for (final row in readRows()) row[1]], everyElement(startsWith('not tried: ')));
    expect(readOrders(), isEmpty);
  });

  group('leaves nobody signed in', () {
    test('when the device cannot reach the server', () async {
      await startServer(_titles, address: '127.0.0.3');

      expect(await newWalk().run(), isFalse);

      expect(readTable(), contains('**Stopped before its end.** Only this PC gets to'));
      expect(readTable(), contains('knows what it knew'));
      expect(server.tokens, isEmpty);
    });

    test('when there is no server', () async {
      await server.stop();

      expect(await newWalk().run(), isFalse);

      expect(readTable(), contains('knows what it knew'));
    });

    for (final what in ['AuthenticateByName', 'Initiate', 'AuthenticateWithQuickConnect']) {
      test('when it is told to end at $what', () async {
        final walk = newWalk(servers: [scratch.path, scratch.path]);
        server.onAsked = (asked) => asked == what ? walk.stop('Told to') : null;

        expect(await walk.run(), isFalse);

        expect(readTable(), contains('**Stopped before its end.** Told to'));
        expect(readTable(), isNot(contains('See for yourself')));
        expect(server.tokens, isEmpty);
      });
    }
  });

  test('gives the device our token where there is no Quick Connect', () async {
    server.hasQuickConnect = false;

    expect(await newWalk().run(), isTrue);

    expect([for (final row in readRows()) row[1]], everyElement('ok'));
    expect(server.tokens, isEmpty);
  });

  group('with Android', () {
    late AndroidTv android;

    void show(String app) => File('${scratch.path}/front').writeAsStringSync('$app\n');

    setUp(() {
      final script = File('${scratch.path}/android.sh')..writeAsStringSync(_android);
      Process.runSync('chmod', ['+x', script.path]);
      android = AndroidTv(_address.address, script.path);
      show('the.home');
    });

    test('takes pictures, opens our app, and sends it back to sleep', () async {
      expect(
        await newWalk(only: ['films', 'app'], android: android).run(),
        isTrue,
        reason: '$told',
      );

      final rows = readRows();
      for (final row in rows) {
        expect(File('${scratch.path}/found/${row.last}').readAsStringSync(), 'picture\n', reason: '$row');
      }
      expect(rows.last[2], contains('in front: our.app, then our.app, afterwards our.app'));
      final asked = File('${scratch.path}/told').readAsLinesSync();
      expect(asked.first, '127.0.0.2 connect');
      expect(asked, contains('127.0.0.2 stop'));
      expect(asked.last, '127.0.0.2 key sleep');
    });

    test('closes our app when it is told to end while that is on', () async {
      final asked = File('${scratch.path}/told');
      final walk = newWalk(only: ['app'], android: android);
      final timer = Timer.periodic(const Duration(milliseconds: 5), (timer) {
        if (asked.existsSync() && asked.readAsStringSync().contains(' start\n')) {
          timer.cancel();
          walk.stop('Told to');
        }
      });
      addTearDown(timer.cancel);

      expect(await walk.run(), isFalse);

      expect(File('${scratch.path}/front').readAsStringSync(), 'the.home\n');
      // The step that was given up on may close it a second time.
      final orders = asked.readAsLinesSync().where((line) => RegExp(' (start|stop|key sleep)').hasMatch(line)).toSet();
      expect(orders, orderedEquals(['127.0.0.2 start', '127.0.0.2 stop', '127.0.0.2 key sleep']));
      expect(readTable(), contains('our app is closed'));
    });

    test('leaves a TV alone that shows something', () async {
      show('some.films');

      expect(await newWalk(android: android).run(), isFalse);

      expect(readTable(), contains('some.films is on its screen, so it is left alone'));
      expect(device.asked, isEmpty);
      expect(File('${scratch.path}/told').readAsStringSync(), isNot(contains('sleep')));
    });
  });

  group('reads its arguments', () {
    test('as they are meant', () {
      final sut = readArguments([
        ...['127.0.0.1', 'found', 'server', '--only', 'films,line', 'other', '--away', '5', '--rest', '1'],
        ...['--android', '--page', 'PAGE', '--port', '99'],
      ])!;

      expect((sut.address.address, sut.folder.path, sut.port, sut.page), ('127.0.0.1', 'found', 99, 'PAGE'));
      expect(sut.servers, ['server', 'other']);
      expect(sut.only, ['line', 'films']);
      expect((sut.pace.away, sut.pace.rest), (const Duration(minutes: 5), const Duration(seconds: 1)));
      expect(sut.android, isNotNull);
    });

    test('and tries everything if not told otherwise', () {
      final sut = readArguments(['127.0.0.1', 'found', 'server'])!;

      expect(sut.only, parts);
      expect((sut.port, sut.page, sut.android), (castPort, null, null));
    });

    for (final words in [
      '',
      '127.0.0.1 found',
      'a-name found server',
      '127.0.0.1 found server --only nonsense',
      '127.0.0.1 found server --away soon',
      '127.0.0.1 found server --away',
      '127.0.0.1 found server --nonsense 1',
    ]) {
      test('but not "$words"', () => expect(readArguments(words.split(' ')), isNull));
    }
  });
}
