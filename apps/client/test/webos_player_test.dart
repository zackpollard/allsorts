import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;

import 'package:client/constants.dart';
import 'package:client/platform/webos/player_library.dart';
import 'package:client/platform/webos/player_services.dart';
import 'package:client/platform/webos/player_window.dart';
import 'package:client/platform/webos/tv_services.dart';
import 'package:client/platform/webos/webos_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'tv_bus.dart';

class _Lines implements Logger {
  final lines = <String>[];

  @override
  void debug(String message) => lines.add(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) => lines.add('$message: $error');
}

typedef _Asked = ({FilmCall call, int place, String text, String options, int value});

/// `films.cc` and the TV behind it. It says yes to everything, and says by itself what a TV says after each call.
class _FakeFilms extends NativeFilms {
  _FakeFilms() : super(DynamicLibrary.process());

  static const film = [
    {
      'sourceInfo': {
        'programInfo': [
          {'duration': 0, 'numVideoTracks': 0, 'numAudioTracks': 0},
        ],
      },
    },
    {
      'sourceInfo': {
        'programInfo': [
          {'duration': 600000, 'numVideoTracks': 1, 'numAudioTracks': 2},
        ],
      },
    },
    {
      'videoInfo': {'width': 1920, 'height': 800},
    },
    {
      'loadCompleted': {'mediaId': 'film-1'},
    },
  ];

  final asked = <_Asked>[];

  /// What it answers. A text is why it says no, and an answer that never comes is none.
  final answers = <FilmCall, FutureOr<Object> Function()>{};

  /// What comes after a yes.
  final events = <FilmCall, List<Map<String, Object?>>>{
    FilmCall.load: film,
    FilmCall.seek: [
      {'seekDone': <String, Object?>{}},
    ],
    FilmCall.unload: [
      {'unloadCompleted': <String, Object?>{}},
    ],
  };

  late FilmTold _tell;

  /// All but how often it was asked where it is.
  Iterable<FilmCall> get calls => asked.map((asked) => asked.call).where((call) => call != FilmCall.position);
  _Asked about(FilmCall call) => asked.lastWhere((asked) => asked.call == call);
  Map<String, Object?> get options =>
      (jsonDecode(about(FilmCall.load).options) as Map<String, Object?>)['option']! as Map<String, Object?>;

  void say(Map<String, Object?> event, {int place = 0}) => _tell(place, 0, 0, Duration.zero, jsonEncode(event));
  void fail(int code, {String text = ''}) => say({
    'error': {'errorCode': code, 'errorText': text},
  });

  @override
  void listen(FilmTold onTold) => _tell = onTold;

  @override
  void ask(int number, FilmCall call, {required int place, String text = '', String options = '', int value = 0}) {
    asked.add((call: call, place: place, text: text, options: options, value: value));
    unawaited(_answer(number, call, place));
  }

  Future<void> _answer(int number, FilmCall call, int place) async {
    // Never while somebody still asks.
    await Future<void>.value();
    final answer = await answers[call]?.call() ?? 0;
    if (answer is String) {
      return _tell(place, number, -1, Duration.zero, answer);
    }

    _tell(place, number, answer as int, const Duration(milliseconds: 3), null);
    for (final event in events[call] ?? const <Map<String, Object?>>[]) {
      say(event, place: place);
    }
  }
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final uri = Uri.parse('http://server/Videos/a/stream.mkv?ApiKey=secret');
  final list = Uri.parse('http://server/Videos/a/main.m3u8?ApiKey=secret');
  late _FakeFilms films;
  late List<(String, Map<Object?, Object?>)> windows;
  late FutureOr<Object?> Function() makeWindow;
  late _Lines logger;
  late FilmWindow window;
  late VideoRangeType? shown;
  late int askedShown;
  late List<(String, double)> volumes;
  late WebosPlayer sut;

  setUp(() {
    films = _FakeFilms();
    windows = [];
    var count = 0;
    makeWindow = () => 'window-${++count}';
    messenger.setMockMethodCallHandler(const MethodChannel('webos/exported_windows'), (call) async {
      windows.add((call.method, call.arguments as Map<Object?, Object?>));
      return call.method == 'create' ? await makeWindow() : null;
    });
    logger = _Lines();
    window = FilmWindow(logger: logger);
    shown = null;
    askedShown = 0;
    volumes = [];
    sut = WebosPlayer(
      films: FilmLibrary(films, logger: logger),
      window: window,
      appId: 'org.everyfin.dev',
      askShownRange: () async {
        askedShown++;
        return shown;
      },
      changeVolume: (film, volume) async => volumes.add((film, volume)),
      readTable: (_) async => '',
    );
  });

  Future<PlayerSession> open({
    Uri? at,
    bool isGrowing = false,
    Duration? start,
    double? aspectRatio,
    bool isSong = false,
    bool hasSound = false,
  }) async {
    final session = await sut.open(
      at ?? uri,
      isGrowing: isGrowing,
      picture: isSong ? null : (aspectRatio: aspectRatio, frameRate: null, mayScreenFollow: false),
      hasSound: hasSound,
    );
    await session.prepare(start: start);
    return session;
  }

  List<PlayerEvent> listen(PlayerSession session) {
    final events = <PlayerEvent>[];
    session.events.listen(events.add);
    return events;
  }

  /// Lets everything happen that waits for nothing.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Matcher fails({bool isRefusal = false, Object? reason}) => throwsA(
    isA<PlayerException>()
        .having((error) => error.isRefusal, 'isRefusal', isRefusal)
        .having((error) => error.reason, 'reason', reason ?? anything),
  );

  group('opens', () {
    const place = Duration(minutes: 3);

    test('a film in a window of its own, and says who asks for it', () async {
      await open();

      expect(windows.first.$1, 'create');
      expect(films.calls, [FilmCall.take, FilmCall.load]);
      expect(films.about(FilmCall.take).text, 'window-1');
      expect(films.about(FilmCall.load).text, '$uri');
      expect(films.about(FilmCall.load).options, isNot(contains('mediaTransportType')));
      expect(films.options, {
        'appId': 'org.everyfin.dev',
        'windowId': 'window-1',
        'transmission': {
          'httpHeader': {'userAgent': 'Everyfin'},
        },
      });
    });

    test('a video in pieces, and says that it is one', () async {
      await open(at: list, isGrowing: true);

      expect(jsonDecode(films.about(FilmCall.load).options), containsPair('mediaTransportType', 'HLS'));
      expect(films.options, containsPair('useSeekableRanges', true));
    });

    test('at a place, and has nothing left to jump where the TV began there', () async {
      final session = await open(start: place);
      expect(films.options['transmission'], containsPair('playTime', {'start': place.inMilliseconds}));

      films.answers[FilmCall.position] = () => place.inMilliseconds - 4000;
      await session.seek(place);
      expect(films.calls, isNot(contains(FilmCall.seek)));

      await session.seek(place);
      expect(films.about(FilmCall.seek).value, place.inMilliseconds);
    });

    test('at a place, and believes the TV that it begins there, which its library learns later', () async {
      films.events[FilmCall.load] = [
        ..._FakeFilms.film.take(3),
        {
          'currentTime': {'currentTime': place.inMilliseconds},
        },
        _FakeFilms.film.last,
      ];
      final session = await open(start: place);

      await session.seek(place);

      expect(films.calls, isNot(contains(FilmCall.seek)));
      expect(await session.getPosition(), place);
    });

    test('at a place, and jumps there where the TV began elsewhere', () async {
      final session = await open(start: place);

      await session.seek(place);

      expect(films.about(FilmCall.seek).value, place.inMilliseconds);
    });

    test('a song without a window, if the TV has none', () async {
      makeWindow = () => null;

      await open(isSong: true);

      expect(films.about(FilmCall.take).text, '');
      expect(films.options, isNot(contains('windowId')));
      expect(sut.pictureSize.value, isNull);
    });

    test('no film without a window', () async {
      makeWindow = () => null;

      await expectLater(open(), fails(reason: contains('window')));

      expect(films.asked, isEmpty);
    });

    test('nothing where the TV has no such library, and says that no other way helps', () async {
      final sut = WebosPlayer(
        films: FilmLibrary(_MissingFilms(), logger: logger),
        window: window,
        appId: 'app',
      );

      await expectLater((await sut.open(uri)).prepare(), throwsA(isA<PlayerMissing>()));
    });

    test('and fails as the TV does, with nothing in it that signs anybody in', () async {
      for (final (code, isRefusal) in [(201, true), (204, true), (300, false), (61440, false)]) {
        films.events[FilmCall.load] = [
          {
            'error': {'errorCode': code, 'errorText': 'No use for $uri'},
          },
        ];
        await expectLater(
          open(),
          fails(isRefusal: isRefusal, reason: allOf(contains('$code'), isNot(contains('secret')))),
        );
      }
      expect(logger.lines.where((line) => line.contains('secret')), isEmpty);
    });

    test('and fails with the reason of the TV when it says no at once', () async {
      films.answers[FilmCall.load] = () => 'There is no room for $uri';

      await expectLater(open(), fails(reason: allOf(contains('no room'), isNot(contains('secret')))));
    });

    test('refuses a film of which the TV finds only the sound, or only the picture', () async {
      void find({required int pictures, required int sounds}) => films.events[FilmCall.load] = [
        {
          'sourceInfo': {
            'programInfo': [
              {'duration': 600000, 'numVideoTracks': pictures, 'numAudioTracks': sounds},
            ],
          },
        },
        {'loadCompleted': <String, Object?>{}},
      ];

      find(pictures: 0, sounds: 1);
      await expectLater(open(), fails(isRefusal: true, reason: contains('picture')));
      await open(isSong: true);

      find(pictures: 1, sounds: 0);
      await expectLater(open(hasSound: true), fails(isRefusal: true, reason: contains('sound')));
      await open();
    });

    test('and is closed at once, whatever the TV is busy with', () async {
      final answer = Completer<Object>();
      films.answers[FilmCall.load] = () => answer.future;
      final session = await sut.open(uri);
      final failing = expectLater(session.prepare(), fails(reason: 'Closed'));
      await settle();

      final closing = session.close();

      await failing;
      await expectLater(session.play(), fails(reason: 'Closed'));
      await closing;
      expect(films.calls, [FilmCall.take, FilmCall.load, FilmCall.unload]);
    });

    test('and is closed before it has a place, which it then gives back', () async {
      final answer = Completer<Object>();
      films.answers[FilmCall.take] = () => answer.future;
      final session = await sut.open(uri);
      final failing = expectLater(session.prepare(), fails(reason: 'Closed'));
      await settle();
      final closing = session.close();
      await failing;

      answer.complete(0);
      await closing;

      expect(films.calls, [FilmCall.take, FilmCall.unload]);
    });
  });

  group('keeps the window', () {
    test('for the next film, which gets a place of its own while the last one still goes', () async {
      films.events.remove(FilmCall.unload);
      final last = await open();
      final closing = last.close();
      await settle();

      await open();
      expect(films.about(FilmCall.load).place, 1);
      expect(windows.map((asked) => asked.$1).where((asked) => asked != 'resize'), ['create']);

      films.say({'unloadCompleted': <String, Object?>{}});
      await closing;
    });

    test('and has only one made, however fast somebody goes on to the next film', () async {
      final made = Completer<String>();
      makeWindow = () => made.future;
      final first = await sut.open(uri, picture: (aspectRatio: null, frameRate: null, mayScreenFollow: false));
      final failing = expectLater(first.prepare(), throwsA(isA<PlayerException>()));
      await settle();
      await first.close();
      await failing;

      final next = open();
      await settle();
      made.complete('window');
      await next;

      expect(windows.map((asked) => asked.$1).where((asked) => asked != 'resize'), ['create']);
    });

    test('until the app was out of sight, and then drops it only once it is free of films', () async {
      final last = await open();
      window.onHidden();
      await open();
      expect(windows.map((asked) => asked.$1).where((asked) => asked != 'resize'), ['create', 'create']);
      expect(films.options['windowId'], 'window-2');

      await last.close();
      final free = FilmWindow(logger: logger);
      await free.open(isFree: true);
      free.onHidden();
      await free.open(isFree: true);
      expect(windows.last.$1, 'dispose');
      expect(windows.last.$2, {'windowId': 'window-3'});
    });

    test('and says that there is no place left when none is', () async {
      for (var film = 0; film < 5; film++) {
        await open();
      }

      await expectLater(open(), fails(reason: contains('no room')));
    });

    testWidgets('and waits for a place whose film goes, but takes none before it has gone', (tester) async {
      films.events.remove(FilmCall.unload);
      for (var film = 0; film < 5; film++) {
        unawaited((await open()).close());
      }
      final opening = expectLater(open(), fails(reason: contains('no room')));
      await tester.pump(filmCloseLimit);
      await opening;
      expect(films.calls.where((call) => call == FilmCall.load), hasLength(5));

      final next = open();
      await tester.pump();
      films.say({'unloadCompleted': <String, Object?>{}}, place: 2);
      final session = await next;
      expect(films.about(FilmCall.load).place, 2);

      // What the others still say is about films that nobody watches any more.
      final events = listen(session);
      for (final place in [0, 1, 3, 4]) {
        films
          ..say({'endOfStream': <String, Object?>{}}, place: place)
          ..say({
            'error': {'errorCode': 300},
          }, place: place);
      }
      await session.play();
      await tester.pump(const Duration(seconds: 1));
      expect(events, isEmpty);
      unawaited(session.close());
      await tester.pump(filmCloseLimit);
    });

    testWidgets('and leaves its place to a film that the TV does not let go', (tester) async {
      final last = await open();
      films.answers[FilmCall.unload] = () => 'It does not go';
      unawaited(last.close());
      await tester.pump(filmCloseLimit);

      window.onHidden();
      await open();
      expect(films.about(FilmCall.load).place, 1);
      expect(windows.map((asked) => asked.$1), isNot(contains('dispose')));
    });

    test('and has the place back at once where there was nothing in it', () async {
      films.events.remove(FilmCall.load);
      films.answers[FilmCall.load] = () => 'No';
      final session = await sut.open(uri);
      await expectLater(session.prepare(), fails(reason: 'No'));

      films.events.remove(FilmCall.unload);
      films.answers[FilmCall.unload] = () => FilmLibrary.nothingThere;
      await session.close();
      films.answers.remove(FilmCall.load);
      films.events[FilmCall.load] = _FakeFilms.film;
      await open();
      expect(films.about(FilmCall.load).place, 0);
    });
  });

  group('shows the picture', () {
    test('in its own shape once it is open, and no longer once it is closed', () async {
      final session = await sut.open(uri, picture: (aspectRatio: 2.4, frameRate: null, mayScreenFollow: false));
      expect(sut.pictureSize.value, isNull);

      await session.prepare();
      expect(sut.pictureSize.value, const Size(1920, 800));

      await session.close();
      expect(sut.pictureSize.value, isNull);
    });

    test('in the shape that the server knows, where the pixels are not square', () async {
      films.events[FilmCall.load] = [
        ..._FakeFilms.film.take(2),
        {
          'videoInfo': {'width': 720, 'height': 576},
        },
        _FakeFilms.film.last,
      ];

      await open(aspectRatio: 16 / 9);

      expect(sut.pictureSize.value!.aspectRatio, closeTo(16 / 9, 0.01));
      final (_, about) = windows.lastWhere((asked) => asked.$1 == 'resize');
      expect(about['srcRect'], [0, 0, 720, 576]);
    });

    test('whole, or zoomed by leaving out what is beyond the screen', () async {
      final screen = WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
      await open();
      final height = screen.width / 2.4;
      Map<Object?, Object?> place() => windows.lastWhere((asked) => asked.$1 == 'resize').$2;
      expect(place(), {
        'windowId': 'window-1',
        'srcRect': [0, 0, 1920, 800],
        'dstRect': [0, ((screen.height - height) / 2).round(), screen.width.round(), height.round()],
      });

      sut.setPictureShape(PictureShape.zoom);

      final width = (800 * screen.aspectRatio).round();
      expect(place(), {
        'windowId': 'window-1',
        'srcRect': [((1920 - width) / 2).round(), 0, width, 800],
        'dstRect': [0, 0, screen.width.round(), screen.height.round()],
      });
    });

    testWidgets('also where the TV never says how large it is', (tester) async {
      films.events[FilmCall.load] = [_FakeFilms.film.last];
      final session = await open(aspectRatio: 4 / 3);
      expect(sut.pictureSize.value, isNull);

      await tester.pump(const Duration(seconds: 2));

      expect(sut.pictureSize.value!.aspectRatio, closeTo(4 / 3, 0.01));
      await session.close();
    });

    test('of the film that is open, and not of one that closes late', () async {
      final last = await open();
      await open();

      await last.close();

      expect(sut.pictureSize.value, isNotNull);
    });
  });

  group('plays', () {
    test('and pauses', () async {
      final session = await open();
      await session.play();
      await session.pause();

      expect(films.calls.skip(2), [FilmCall.play, FilmCall.pause]);
      await session.close();
    });

    test('from where the last of several jumps goes, one at a time', () async {
      final session = await open();
      films.events.remove(FilmCall.seek);
      final jumps = [
        for (final seconds in [10, 20, 30]) session.seek(Duration(seconds: seconds)),
      ];
      await settle();
      expect(films.asked.where((asked) => asked.call == FilmCall.seek).map((asked) => asked.value), [10000]);

      films.say({'seekDone': <String, Object?>{}});
      await settle();
      expect(films.asked.where((asked) => asked.call == FilmCall.seek).map((asked) => asked.value), [10000, 30000]);

      // The TV may say it twice.
      films
        ..say({'seekDone': <String, Object?>{}})
        ..say({'seekDone': <String, Object?>{}});
      await jumps.wait;
    });

    group('from where it was sent, though the library still names the old place,', () {
      const old = 300000;
      void tell(int milliseconds) => films.say({
        'currentTime': {'currentTime': milliseconds},
      });
      void wait({required bool isOver}) => films.say({isOver ? 'bufferingEnd' : 'bufferingStart': <String, Object?>{}});
      late PlayerSession session;

      setUp(() async {
        session = await open();
        await session.play();
        films.answers[FilmCall.position] = () => old;
      });

      for (final (where, place) in [
        ('further on', const Duration(minutes: 9)),
        ('further back', const Duration(minutes: 1)),
        ('close by', const Duration(minutes: 5, seconds: 10)),
        ('near the end', const Duration(minutes: 10, milliseconds: -200)),
      ]) {
        test('$where, until the TV names a time from there', () async {
          await session.seek(place);
          expect(await session.getPosition(), place);

          wait(isOver: false);
          tell(old + 200);
          expect(await session.getPosition(), place);

          wait(isOver: true);
          expect(await session.getPosition(), place);

          films.answers[FilmCall.position] = () => place.inMilliseconds + 100;
          tell(place.inMilliseconds + 80);
          expect((await session.getPosition()).inMilliseconds, place.inMilliseconds + 100);
        });
      }

      test('after two jumps right after each other', () async {
        await session.seek(const Duration(minutes: 1));
        wait(isOver: false);
        await session.seek(const Duration(minutes: 9));
        expect(await session.getPosition(), const Duration(minutes: 9));

        wait(isOver: false);
        wait(isOver: true);
        tell(60200);
        expect(await session.getPosition(), const Duration(minutes: 9));
      });

      test('until it goes on there, also when the TV does not say that it waits no longer', () async {
        await session.seek(const Duration(minutes: 9));
        wait(isOver: false);
        films.answers[FilmCall.position] = () => 540300;
        tell(540200);

        expect((await session.getPosition()).inMilliseconds, 540300);
      });

      test('and says so when the TV never went there', () async {
        await session.seek(const Duration(minutes: 9));
        wait(isOver: false);
        wait(isOver: true);
        tell(old + 200);

        expect((await session.getPosition()).inMilliseconds, old);
      });
    });

    test('on after a jump that the TV did not make, and says so', () async {
      final session = await open();
      final events = listen(session);
      films.events[FilmCall.seek] = [
        {
          'error': {'errorCode': 700, 'errorText': ''},
        },
      ];

      await expectLater(session.seek(const Duration(hours: 1)), fails(reason: contains('700')));
      expect(events, isEmpty);

      films.events[FilmCall.seek] = [
        {
          'error': {'errorCode': 700, 'errorText': 'Not in $uri'},
        },
      ];
      await expectLater(
        session.seek(const Duration(hours: 1)),
        fails(reason: allOf(contains('stream.mkv'), isNot(contains('secret')))),
      );

      films.events[FilmCall.seek] = [
        {'seekDone': <String, Object?>{}},
      ];
      await session.seek(const Duration(minutes: 1));
    });

    testWidgets('to the end when somebody jumps there and the TV only says that it is over', (tester) async {
      final session = await open();
      final events = listen(session);
      await session.play();
      films.events[FilmCall.seek] = [
        {'endOfStream': <String, Object?>{}},
      ];

      await session.seek(const Duration(minutes: 10));
      await tester.pump(const Duration(seconds: 2));

      expect(events, [isA<PlayerEnded>()]);
    });

    testWidgets('on after a jump, whatever the TV says late of the end before it', (tester) async {
      final session = await open();
      final events = listen(session);
      await session.play();
      films.events[FilmCall.seek] = [
        {'endOfStream': <String, Object?>{}},
        {'seekDone': <String, Object?>{}},
      ];

      await session.seek(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 2));

      expect(events, isEmpty);
    });

    test('with the sound of that number, and says when there is none', () async {
      final session = await open();
      int? count;

      expect(await session.selectAudio((found) => (count = found) - 1), isTrue);
      expect((count, films.about(FilmCall.sound).value), (2, 1));
      expect(await session.selectAudio((_) => null), isFalse);

      films.answers[FilmCall.sound] = () => 'Not that one';
      expect(await session.selectAudio((_) => 0), isFalse);
    });

    test('faster once it plays, and says when the TV cannot', () async {
      final session = await open();
      expect(await session.setSpeed(1.5), isTrue);
      expect(films.calls, isNot(contains(FilmCall.speed)));

      await session.play();
      await settle();
      expect(films.about(FilmCall.speed).value, 1500);

      films.events[FilmCall.speed] = [
        {
          'error': {'errorCode': 701, 'errorText': ''},
        },
      ];
      expect(await session.setSpeed(2), isFalse);
      films.answers[FilmCall.speed] = () => 'No';
      expect(await session.setSpeed(0.5), isFalse);

      // The app shows the last speed that the TV took.
      films.answers.remove(FilmCall.speed);
      films.events.remove(FilmCall.speed);
      final before = films.calls.where((call) => call == FilmCall.speed).length;
      await session.pause();
      await session.play();
      await settle();
      expect(films.calls.where((call) => call == FilmCall.speed), hasLength(before));
      await session.close();
    });

    test('and says where it is, also when the TV does not', () async {
      final session = await open();
      films.answers[FilmCall.position] = () => 61000;
      expect(await session.getPosition(), const Duration(seconds: 61));

      films.answers[FilmCall.position] = () => 'Not now';
      expect(await session.getPosition(), const Duration(seconds: 61));

      films.say({
        'currentTime': {'currentTime': 62500},
      });
      expect(await session.getPosition(), const Duration(milliseconds: 62500));
    });

    test('and says how much waits to be shown', () async {
      final session = await open();
      films.say({
        'bufferRange': {'beginTime': 0, 'endTime': 30, 'remainingTime': 21000, 'percent': 40},
      });
      expect((await session.getArrival()).buffered, const Duration(seconds: 21));

      // All that is left.
      films
        ..say({
          'currentTime': {'currentTime': 540000},
        })
        ..say({
          'bufferRange': {'beginTime': 0, 'endTime': 600, 'remainingTime': -1, 'percent': 100},
        });
      expect((await session.getArrival()).buffered, const Duration(minutes: 1));
    });

    test('and says what the screen shows', () async {
      shown = VideoRangeType.dovi;
      expect(await (await open()).getShownRange(), (range: VideoRangeType.dovi, isConverted: false));

      shown = VideoRangeType.hdr10;
      final session = await open();
      expect(await session.getShownRange(), (range: VideoRangeType.hdr10, isConverted: false));
      films.say({
        'videoInfo': {'width': 1920, 'height': 1080, 'hdrType': 'HLG'},
      }, place: 1);
      expect(await session.getShownRange(), (range: VideoRangeType.hlg, isConverted: false));
    });

    testWidgets('and asks what the screen shows no more often than that can change', (tester) async {
      final session = await open();
      await [session.getShownRange(), session.getShownRange()].wait;
      expect(await session.getShownRange(), isNull);
      expect(askedShown, 1);

      // The TV may take a moment to change over.
      shown = VideoRangeType.hdr10;
      await tester.pump(const Duration(seconds: 2));
      expect((await session.getShownRange())?.range, VideoRangeType.hdr10);
      expect(askedShown, 2);

      await tester.pump(const Duration(minutes: 1));
      expect((await session.getShownRange())?.range, VideoRangeType.hdr10);
      expect(askedShown, 2);

      films.say(_FakeFilms.film[2]);
      await session.getShownRange();
      expect(askedShown, 3);
      await session.close();
    });

    test('as loud as it is told, by the name that the TV has for it', () async {
      final session = await open();
      await session.setVolume(1);
      expect(volumes, isEmpty);

      await session.setVolume(0.4);
      expect(volumes, [('film-1', 0.4)]);
    });
  });

  group('says', () {
    testWidgets('once that it is over, when the last of it was seen', (tester) async {
      final session = await open();
      final events = listen(session);
      await session.play();
      films.answers[FilmCall.position] = () => 599300;
      await session.getPosition();
      films
        ..say({'endOfStream': <String, Object?>{}})
        ..say({'endOfStream': <String, Object?>{}});
      await tester.pump(const Duration(milliseconds: 600));
      expect(events, isEmpty);

      await tester.pump(const Duration(seconds: 5));
      expect(events, [isA<PlayerEnded>()]);

      // Whoever watches the end again hears it again.
      await session.seek(const Duration(seconds: 599));
      films.say({'endOfStream': <String, Object?>{}});
      await tester.pump(const Duration(seconds: 5));
      expect(events, hasLength(2));
    });

    test('that it is over once it is to play, when it was to begin past its end', () async {
      films.events[FilmCall.load] = [
        {'endOfStream': <String, Object?>{}},
      ];
      final session = await open(start: const Duration(hours: 9));
      final events = listen(session);
      await settle();
      expect(events, isEmpty);

      await session.play();
      await settle();
      expect(events, [isA<PlayerEnded>()]);
    });

    testWidgets('nothing of the end when somebody jumped back before it', (tester) async {
      final session = await open();
      final events = listen(session);
      await session.play();
      films.answers[FilmCall.position] = () => 599300;
      await session.getPosition();
      films.say({'endOfStream': <String, Object?>{}});

      await session.seek(Duration.zero);
      await tester.pump(const Duration(seconds: 5));

      expect(events, isEmpty);
    });

    test('what went wrong in the middle, and whether something else has the decoder', () async {
      final session = await open();
      final events = listen(session);
      films
        ..fail(61441)
        ..fail(300, text: '$uri')
        ..fail(600)
        ..fail(201);
      await settle();

      expect(events.map((event) => (event as PlayerFailed).isDecoderLost), [false, true, false]);
      expect(events.map((event) => (event as PlayerFailed).isRefusal), [false, false, true]);
      expect((events.first as PlayerFailed).reason, allOf(contains('300'), isNot(contains('secret'))));
    });

    test('nothing once it is closed, whatever the TV still says', () async {
      final session = await open();
      final events = listen(session);
      await session.close();

      films
        ..fail(300)
        ..say({'endOfStream': <String, Object?>{}});
      await settle();

      expect(events, isEmpty);
      expect(sut.pictureSize.value, isNull);
    });
  });

  group('closes', () {
    test('once, and refuses everything afterwards but what only wants to know how it goes', () async {
      final session = await open();
      await (session.close(), session.close()).wait;
      await session.close();
      expect(films.calls.where((call) => call == FilmCall.unload), hasLength(1));

      for (final ask in [session.play, session.pause, session.getPosition, () => session.seek(Duration.zero)]) {
        await expectLater(ask(), fails(reason: 'Closed'));
      }
      expect(await session.setSpeed(2), isTrue);
      await session.setVolume(0.2);
      expect(volumes, isEmpty);
      expect(await session.getShownRange(), isNull);
      expect(await session.getPictureWork(), isNull);
      expect((await session.getArrival()).received, isNull);
    });

    test('when the film is gone, and not before', () async {
      films.events.remove(FilmCall.unload);
      final session = await open();
      var isClosed = false;
      unawaited(session.close().then((_) => isClosed = true));
      await settle();
      expect(isClosed, isFalse);

      films
        ..say({'unloadCompleted': <String, Object?>{}})
        ..say({'unloadCompleted': <String, Object?>{}});
      await settle();
      expect(isClosed, isTrue);
    });

    for (final (what, forget) in <(String, void Function(_FakeFilms))>[
      ('says that the film is gone', (films) => films.events.remove(FilmCall.unload)),
      ('answers', (films) => films.answers[FilmCall.unload] = () => Completer<Object>().future),
    ]) {
      testWidgets('after a while when the TV never $what, and the next film has another place', (tester) async {
        forget(films);
        final session = await open();
        var isClosed = false;
        unawaited(session.close().then((_) => isClosed = true));
        await tester.pump(filmCloseLimit - const Duration(seconds: 1));
        expect(isClosed, isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(isClosed, isTrue);

        await open();
        expect(films.about(FilmCall.load).place, 1);
      });
    }
  });

  group('asks the rest of the TV', () {
    late TvBus bus;
    late PlayerServices services;
    setUp(() {
      bus = TvBus();
      services = PlayerServices(TvServices(logger), logger: logger, appId: 'org.everyfin.dev');
    });

    const outputs = 'com.webos.service.videooutput/getStatus';
    Map<String, Object?> show(String kind, {String app = 'org.everyfin.dev', bool isConnected = true}) => {
      'returnValue': true,
      'video': [
        {'sink': 'MAIN', 'connected': false, 'appId': 'unknown', 'videoInfo': null},
        {
          'sink': 'SUB0',
          'connected': isConnected,
          'appId': app,
          'videoInfo': {'hdrType': kind},
        },
      ],
    };

    for (final (said, range) in [
      ('DolbyVision', VideoRangeType.dovi),
      ('HDR10', VideoRangeType.hdr10),
      ('HLG', VideoRangeType.hlg),
      // Nobody has seen yet whether a TV says this of a film that it shows in HDR, and such a film would be converted.
      ('none', null),
    ]) {
      test('what it shows, which is $range when it says $said', () async {
        bus.answers[outputs] = show(said);

        expect(await services.askShownRange(), range);
        expect(logger.lines, contains('The TV says that it shows $said'));
      });
    }

    test('what it shows of this app, and not of another', () async {
      bus.answers[outputs] = show('HDR10', app: 'com.webos.app.hdmi1');
      expect(await services.askShownRange(), isNull);

      bus.answers[outputs] = show('HDR10', isConnected: false);
      expect(await services.askShownRange(), isNull);
    });

    testWidgets('what it shows, and again when it was only slow', (tester) async {
      bus.silent.add(outputs);
      final asking = services.askShownRange();
      await tester.pump(const Duration(seconds: 2));
      expect(await asking, isNull);

      bus.silent.clear();
      bus.answers[outputs] = show('HDR10');
      expect(await services.askShownRange(), VideoRangeType.hdr10);
    });

    test('what it shows, and not again after a no', () async {
      expect(await services.askShownRange(), isNull);
      expect(await services.askShownRange(), isNull);
      expect(bus.questionsFor(outputs), hasLength(1));
    });

    test('to be louder, and not again after a no', () async {
      const address = 'com.webos.media/setVolume';
      bus.answers[address] = {'returnValue': true};
      await services.changeVolume('film-1', 0.25);
      expect(bus.questionsFor(address), [
        {'mediaId': 'film-1', 'volume': 25},
      ]);

      bus.answers.remove(address);
      await services.changeVolume('film-1', 0.5);
      await services.changeVolume('film-1', 0.75);
      expect(bus.questionsFor(address), hasLength(2));
    });
  });

  testWidgets('waits for no call longer than its time, and writes down how long each took', (tester) async {
    final session = await open();
    films.answers[FilmCall.play] = () => Completer<Object>().future;
    final failing = expectLater(session.play(), fails(reason: contains('does not answer')));
    await tester.pump(filmCallLimit);
    await failing;

    final lines = logger.lines.where((line) => line.startsWith('Film 0'));
    expect(lines, contains('Film 0 load took 3 ms'));
    expect(lines, contains('Film 0 play got no answer for ${filmCallLimit.inMilliseconds} ms'));
  });
}

class _MissingFilms extends NativeFilms {
  _MissingFilms() : super(DynamicLibrary.process());

  late FilmTold _tell;

  @override
  void listen(FilmTold onTold) => _tell = onTold;

  @override
  void ask(int number, FilmCall call, {required int place, String text = '', String options = '', int value = 0}) =>
      scheduleMicrotask(() => _tell(place, number, -2, Duration.zero, 'libNDL_media.so.1: cannot open it'));
}
