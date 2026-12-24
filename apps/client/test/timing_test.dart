import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:client/dev/app_launch.dart';
import 'package:client/dev/timing.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

const _beat = 16667;

/// Built in the first 5 ms after [start] and on the screen 10 ms after it.
FrameTiming _frameAt(int start) => FrameTiming(
  vsyncStart: start,
  buildStart: start,
  buildFinish: start + 5000,
  rasterStart: start + 5000,
  rasterFinish: start + 10000,
  rasterFinishWallTime: start + 10000,
);

List<FrameTiming> _framesAt(List<int> beats) => [for (final beat in beats) _frameAt(beat * _beat)];

/// Answers when told to.
class _SlowTransport implements ApiTransport {
  final answer = Completer<ApiResponse>();

  @override
  Future<ApiResponse> send(ApiRequest request) => answer.future;
}

void main() {
  group('summarizeFrames', () {
    test('says how evenly the screen moved', () {
      expect(summarizeFrames(_framesAt([0, 1, 2, 4])), {
        'frames': 4,
        'gap50': '16.7',
        'gap95': '33.3',
        'gap99': '33.3',
        'build95': '5.0',
        'raster95': '5.0',
        'dropped': 1,
      });
    });

    for (final (name, beats) in [
      ('nothing', <int>[]),
      ('one frame', [0]),
      ('frames far apart', [0, 100, 200]),
    ]) {
      test('only counts $name, which is no movement', () {
        expect(summarizeFrames(_framesAt(beats)), {'frames': beats.length});
      });
    }
  });

  group('a run', () {
    test('counts what is drawn from the press to the end of the frame that shows it', () {
      final run = Run(start: 1000)
        ..note(Moment.page, at: 2000)
        ..note(Moment.content, at: 50000);

      final times = run.close([_frameAt(3000), _frameAt(52000)]);

      expect(times, containsPair('first', 12.0));
      expect(times, containsPair('page', 12.0));
      expect(times, containsPair('content', 61.0));
    });

    test('counts what is not drawn from the press to when it happened', () {
      final run = Run(start: 1000)..note(Moment.answered, at: 26000);

      expect(run.close([_frameAt(30000)]), containsPair('answered', 25.0));
    });

    test('counts from the launch when that is known', () {
      final run = Run(start: 500000)..note(Moment.platform, at: 600000);

      final times = run.close([_frameAt(700000)], from: 0);

      expect(times, containsPair('platform', 600.0));
      expect(times, containsPair('first', 710.0));
    });

    test('leaves out frames of the press before', () {
      final run = Run(start: 50000);

      expect(run.close([_frameAt(20000), _frameAt(60000)]), containsPair('first', 20.0));
    });

    test('says nothing about what never reached the screen', () {
      final run = Run(start: 0)..note(Moment.content, at: 90000);

      final times = run.close([_frameAt(1000)]);

      expect(times, isNot(contains('content')));
      expect(times, isNot(contains('picture')));
      expect(times, isNot(contains('missing')));
    });

    test('keeps the first time of each moment', () {
      final run = Run(start: 0)
        ..note(Moment.answered, at: 1000)
        ..note(Moment.answered, at: 9000);

      expect(run.close([]), containsPair('answered', 1.0));
    });

    test('counts frames until the screen rests, and those that came too late', () {
      final times = Run(start: 0).close(_framesAt([0, 1, 3, 4, 30, 31]));

      expect(times, containsPair('frames', 4));
      expect(times, containsPair('missed', 1));
      expect(times, containsPair('slowest', 10.0));
    });

    test('counts questions that had to wait for the answer to another', () {
      final run = Run(start: 0);
      final (first, beside) = (run.noteQuestion(at: 1), run.noteQuestion(at: 2));
      first(at: 10);
      beside(at: 20);
      run.noteQuestion(at: 30)(at: 40);
      run.noteQuestion(at: 50);

      final times = run.close([]);

      expect(times, containsPair('questions', 4));
      expect(times, containsPair('inTurn', 2));
    });
  });

  group('pictures', () {
    testWidgets('count when the last one in view has come', (tester) async {
      final (near, late, far) = (GlobalKey(), GlobalKey(), GlobalKey());
      await tester.pumpWidget(
        Stack(
          textDirection: TextDirection.ltr,
          children: [
            Positioned(left: 0, top: 0, width: 10, height: 10, child: SizedBox(key: near)),
            Positioned(left: 20, top: 0, width: 10, height: 10, child: SizedBox(key: late)),
            Positioned(left: 5000, top: 0, width: 10, height: 10, child: SizedBox(key: far)),
          ],
        ),
      );
      final run = Run(start: 0)
        ..notePicture(near.currentContext!, isThere: true, at: 1000)
        ..notePicture(late.currentContext!, isThere: false)
        ..notePicture(late.currentContext!, isThere: true, at: 30000)
        ..notePicture(far.currentContext!, isThere: true, at: 90000);

      final times = run.close([_frameAt(2000), _frameAt(40000), _frameAt(100000)]);

      expect(times, containsPair('picture', 50.0));
      expect(times, isNot(contains('missing')));
    });

    testWidgets('that never came are counted', (tester) async {
      final place = GlobalKey();
      await tester.pumpWidget(SizedBox(key: place));
      final run = Run(start: 0)..notePicture(place.currentContext!, isThere: false);

      final times = run.close([_frameAt(0)]);

      expect(times, containsPair('missing', 1));
      expect(times, isNot(contains('picture')));
    });
  });

  group('waiting for everything', () {
    testWidgets('ends after a rest', (tester) async {
      final run = beginRun();
      bool? isWhole;
      unawaited(run.settle().then((whole) => isWhole = whole));

      await tester.pump(const Duration(seconds: 1));
      mark(Moment.content);
      await tester.pump(const Duration(seconds: 1));
      expect(isWhole, isNull);

      await tester.pump(const Duration(seconds: 1));
      expect(isWhole, isTrue);
    });

    testWidgets('waits for the answer of the server', (tester) async {
      final run = beginRun();
      final server = _SlowTransport();
      final question = TimedTransport(server).send(ApiRequest(method: 'GET', uri: Uri(), headers: const {}));
      bool? isWhole;
      unawaited(run.settle().then((whole) => isWhole = whole));

      await tester.pump(const Duration(seconds: 5));
      expect(isWhole, isNull);

      server.answer.complete(const ApiResponse(200));
      await question;
      await tester.pump(const Duration(seconds: 2));
      expect(isWhole, isTrue);
      expect(run.close([]), containsPair('questions', 1));
    });

    testWidgets('gives up on what never comes', (tester) async {
      final run = beginRun();
      mark(Moment.answered);
      bool? isWhole;
      unawaited(run.settle().then((whole) => isWhole = whole));

      await tester.pump(const Duration(seconds: 21));

      expect(isWhole, isFalse);
    });

    testWidgets('ends with the next press', (tester) async {
      final run = beginRun();
      bool? isWhole;
      unawaited(run.settle().then((whole) => isWhole = whole));

      beginRun();
      await tester.pump(const Duration(milliseconds: 100));

      expect(isWhole, isFalse);
    });
  });

  group('a mark', () {
    test('counts the same cards once', () {
      final cards = Object();
      beginRun();
      markCards(cards);
      final next = beginRun();

      markCards(cards);
      expect(next.has(Moment.cards), isFalse);

      markCards(Object());
      expect(next.has(Moment.cards), isTrue);
    });

    testWidgets('follows the player until its picture moves', (tester) async {
      final run = beginRun();
      var position = const Duration(minutes: 5);
      unawaited(markMoving(() async => position));

      await tester.pump(const Duration(milliseconds: 200));
      expect(run.has(Moment.moving), isFalse);

      position += const Duration(milliseconds: 40);
      await tester.pump(const Duration(milliseconds: 50));
      expect(run.has(Moment.moving), isTrue);
    });

    testWidgets('leaves a player that was closed', (tester) async {
      final run = beginRun();

      await markMoving(() async => throw const PlayerException('closed'));

      expect(run.has(Moment.moving), isFalse);
    });
  });

  testWidgets('every page that comes, goes or takes the place of another is seen', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    Route<void> newPage() => PageRouteBuilder(pageBuilder: (_, _, _) => const SizedBox());
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Navigator(key: navigator, observers: [PageObserver()], onGenerateRoute: (_) => newPage()),
      ),
    );

    for (final change in [
      () => navigator.currentState!.push(newPage()),
      () => navigator.currentState!.pushReplacement(newPage()),
      () => navigator.currentState!.pop(),
    ]) {
      final run = beginRun();
      change();
      await tester.pumpAndSettle();
      expect(run.has(Moment.page), isTrue);
    }
  });

  group('the launch', () {
    test('is known from the kernel', () {
      final launch = readLaunch();

      expect(launch[LaunchPoint.process], lessThan(Run().start));
    }, skip: !Platform.isLinux);

    test('is read as Tizen writes it', () {
      expect(readLaunchTime('288/504554379'), 288504554);
    });

    test('is unknown when it is written in another way', () {
      expect(readLaunchTime(null), isNull);
      expect(readLaunchTime('soon'), isNull);
      expect(readLaunchTime('288/soon'), isNull);
    });

    for (final (program, known, origin) in [
      ('runner', LaunchPoint.values, LaunchPoint.launch),
      ('runner', [LaunchPoint.process, LaunchPoint.engine], LaunchPoint.process),
      ('dotnet-loader', [LaunchPoint.process, LaunchPoint.engine], LaunchPoint.engine),
      ('dotnet-loader', [LaunchPoint.process], LaunchPoint.process),
      ('runner', <LaunchPoint>[], null),
    ]) {
      test(
        'of $program is counted from ${origin?.name} when it tells of ${[for (final point in known) point.name]}',
        () {
          expect(findOrigin({for (final point in known) point: 0}, program: program), origin);
        },
      );
    }
  });
}
