import 'dart:async';

import 'package:client/platform/android/android_player.dart';
import 'package:client/platform/shared/system_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'harness.dart';

/// Media3 as far as the app can tell: it answers what `Videos.kt` answers.
class _FakeMedia3 {
  _FakeMedia3(this._messenger) {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      final about = call.arguments as Map<Object?, Object?>? ?? const {};
      calls.add((call.method, about));
      return await answers[call.method]?.call();
    });
  }

  static const _channel = MethodChannel('client/video');

  final TestDefaultBinaryMessenger _messenger;
  final calls = <(String, Map<Object?, Object?>)>[];
  final answers = <String, FutureOr<Object?> Function()>{
    'getPosition': () => 0,
    'countSounds': () => 2,
    'chooseSound': () => true,
    'setSpeed': () => true,
  };

  Iterable<String> get asked => calls.map((call) => call.$1);

  /// What the last call of this name was about.
  Map<Object?, Object?> about(String name) => calls.lastWhere((call) => call.$1 == name).$2;

  Future<void> tell(int video, String what, [Map<String, Object?> about = const {}]) =>
      _messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall(what, {'id': video, ...about})),
        (_) {},
      );
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final uri = Uri.parse('http://server/Videos/a/stream.mkv?ApiKey=secret');
  late _FakeMedia3 media3;
  late AndroidPlayer sut;
  late MemoryLogger logger;
  setUp(() {
    media3 = _FakeMedia3(messenger);
    sut = AndroidPlayer(logger = MemoryLogger());
  });

  Future<PlayerSession> open({bool isGrowing = false, Duration? start, double? aspectRatio}) async {
    final session = await sut.open(
      uri,
      isGrowing: isGrowing,
      picture: (aspectRatio: aspectRatio, frameRate: null, mayScreenFollow: true),
    );
    await session.prepare(start: start);
    return session;
  }

  Matcher fails({required bool isRefusal, Object? reason}) => throwsA(
    isA<PlayerException>()
        .having((error) => error.isRefusal, 'isRefusal', isRefusal)
        .having((error) => error.reason, 'reason', reason ?? anything),
  );

  group('opens', () {
    const place = Duration(minutes: 3);

    test('a film, and says that it has to have a picture and sound, and how many pictures a second', () async {
      await sut.open(uri, picture: (aspectRatio: null, frameRate: 23.976, mayScreenFollow: true), hasSound: true);
      expect(media3.about('open'), {
        'id': 1,
        'uri': '$uri',
        'agent': 'Everyfin',
        'isGrowing': false,
        'hasPicture': true,
        'hasSound': true,
        'isSoundAlone': false,
        'frameRate': 23.976,
        'mayScreenFollow': true,
      });

      await sut.open(uri);
      expect(
        media3.about('open'),
        allOf(
          containsPair('hasPicture', false),
          containsPair('hasSound', false),
          containsPair('mayScreenFollow', false),
        ),
      );
    });

    test('the sound of one that has a picture, which nobody sees', () async {
      await sut.open(uri, isSoundAlone: true);

      expect(media3.about('open'), allOf(containsPair('hasPicture', false), containsPair('isSoundAlone', true)));
    });

    test('a film for which the screen stays as it is, and still says how many pictures to wait for', () async {
      await sut.open(uri, picture: (aspectRatio: null, frameRate: 0.5, mayScreenFollow: false));

      expect(media3.about('open'), allOf(containsPair('frameRate', 0.5), containsPair('mayScreenFollow', false)));
    });

    test('at a place, and has nothing left to jump', () async {
      final session = await open(start: place);
      expect(media3.about('prepare')['start'], place.inMilliseconds);

      await session.seek(place);
      expect(media3.asked, isNot(contains('seek')));

      await session.seek(place);
      expect(media3.about('seek')['to'], place.inMilliseconds);
    });

    test('what is still being made at its beginning, where it is told to go once it plays', () async {
      final session = await open(isGrowing: true);
      await session.play();
      media3.answers['getPosition'] = () => 700;

      await session.seek(Duration.zero);

      expect(media3.asked, isNot(contains('seek')));
    });

    test('and fails as the player does, with nothing in it that signs anybody in', () async {
      media3.answers['prepare'] = () => throw PlatformException(code: 'refused', message: 'No use for $uri');
      await expectLater(open(), fails(isRefusal: true, reason: isNot(contains('secret'))));

      media3.answers['prepare'] = () => throw PlatformException(code: 'failed', message: 'It is gone');
      await expectLater(open(), fails(isRefusal: false, reason: 'It is gone'));
    });

    test('and notes when the player begins again by itself, which is no failure', () async {
      final answer = Completer<void>();
      media3.answers['prepare'] = () => answer.future;
      final session = await sut.open(uri);
      final events = <PlayerEvent>[];
      session.events.listen(events.add);
      final preparing = session.prepare();

      await media3.tell(1, 'again', {'reason': 'The chip refused $uri', 'wait': 1000});
      answer.complete();
      await preparing;

      expect(logger.errors, [
        allOf(contains('Media3'), contains('1000 ms'), contains('The chip refused'), isNot(contains('secret'))),
      ]);
      expect(events, isEmpty);
    });

    test('and is closed at once, whatever the player waits for', () async {
      final answer = Completer<void>();
      media3.answers['prepare'] = media3.answers['close'] = () => answer.future;
      final session = await sut.open(uri);
      final failing = expectLater(session.prepare(), fails(isRefusal: false));

      await session.close();

      await failing;
      await expectLater(session.play(), fails(isRefusal: false));
      expect(media3.asked, ['open', 'prepare', 'close']);
      answer.complete();
    });
  });

  test('says when nothing follows, after the last film is closed', () async {
    final session = await open();
    await session.close();

    sut.rest();

    expect(media3.asked, ['open', 'prepare', 'close', 'rest']);
  });

  group('shows the picture', () {
    Future<void> tellSize(int video, double width, double height) =>
        media3.tell(video, 'picture', {'width': width, 'height': height});

    test('only once the video is ready, and no longer once it is closed', () async {
      final session = await sut.open(uri);
      await tellSize(1, 1920, 1080);
      expect(sut.pictureSize.value, isNull);

      await session.prepare();
      expect(sut.pictureSize.value, const Size(1920, 1080));

      await session.close();
      expect(sut.pictureSize.value, isNull);
    });

    test('of the video that is open, and not of the last one', () async {
      final last = await open();
      await open();
      await tellSize(1, 640, 480);
      await last.close();
      expect(sut.pictureSize.value, isNull);

      await tellSize(2, 1280, 720);
      expect(sut.pictureSize.value, const Size(1280, 720));
    });

    test('in the shape that the server knows', () async {
      await open(aspectRatio: 16 / 9);
      await tellSize(1, 720, 576);

      expect(sut.pictureSize.value, const Size(1024, 576));
    });

    testWidgets('where the app leaves room for it, in every shape and on every screen', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      Map<Object?, Object?> newPlace(int left, int top, int width, int height) => {
        'left': left,
        'top': top,
        'width': width,
        'height': height,
      };
      await open();
      await tellSize(1, 1440, 1080);
      expect(media3.about('place'), newPlace(240, 0, 1440, 1080));

      sut.setPictureShape(PictureShape.zoom);
      expect(media3.about('place'), newPlace(0, -180, 1920, 1440));

      sut.setPictureShape(PictureShape.stretch);
      expect(media3.about('place'), newPlace(0, 0, 1920, 1080));

      sut.setPictureShape(PictureShape.fit);
      sut.moveTo(const Rect.fromLTWH(0, 141, 1170, 658));
      expect(media3.about('place'), newPlace(146, 141, 878, 658));
    });
  });

  group('while it plays', () {
    test('tells of the end and of what goes wrong, as long as it is open', () async {
      final session = await open();
      final events = <PlayerEvent>[];
      session.events.listen(events.add);

      await media3.tell(1, 'ended');
      await media3.tell(1, 'failed', {'reason': 'Lost $uri', 'isRefusal': true, 'isDecoderLost': true});
      await pumpEventQueue();
      expect(events, [
        isA<PlayerEnded>(),
        isA<PlayerFailed>()
            .having((event) => event.isRefusal, 'isRefusal', isTrue)
            .having((event) => event.isDecoderLost, 'isDecoderLost', isTrue)
            .having((event) => event.reason, 'reason', isNot(contains('secret'))),
      ]);

      await session.close();
      await media3.tell(1, 'ended');
      expect(events, hasLength(2));
    });

    test('picks sound by its order, and says when it cannot', () async {
      final session = await open();

      expect(await session.selectAudio((count) => count - 1), isTrue);
      expect(media3.about('chooseSound')['ordinal'], 1);
      expect(await session.selectAudio((_) => null), isFalse);

      media3.answers['chooseSound'] = () => false;
      expect(await session.selectAudio((_) => 0), isFalse);
    });

    test('has the rest come in with another quality', () async {
      final session = await open();

      await session.setBitrate(8000000);

      expect(media3.about('setBitrate')['bitrate'], 8000000);
    });

    test('says when the speed is not its own to change', () async {
      final session = await open();
      expect(await session.setSpeed(1.5), isTrue);
      expect(media3.about('setSpeed')['speed'], 1.5);

      media3.answers['setSpeed'] = () => false;
      expect(await session.setSpeed(1.5), isFalse);
    });

    test('knows what came in', () async {
      final session = await open();
      media3.answers['describe'] = () => {'received': 5000, 'busy': 300, 'buffered': 1200};
      final arrival = await session.getArrival();
      expect((arrival.received, arrival.buffered), (5000, const Duration(milliseconds: 1200)));
      expect(arrival.busy, const Duration(milliseconds: 300));
    });

    test('has nothing to tell once it is closed', () async {
      final session = await open();
      await session.close();

      final arrival = await session.getArrival();
      expect((arrival.received, arrival.buffered), (null, null));
      expect(await session.getShownRange(), isNull);
      expect(await session.getPictureWork(), isNull);
    });

    test('knows what makes the pictures, and how well', () async {
      final session = await open();
      for (final (isChip, decoder) in [(true, PictureDecoder.graphicsChip), (false, PictureDecoder.processor)]) {
        media3.answers['describe'] = () => {
          'hasPicture': true,
          'isChip': isChip,
          'decoder': 'c2.maker.hevc.decoder',
          'dropped': 2,
          'screenRate': 24.0,
          'tries': 2,
        };
        expect(await session.getPictureWork(), (
          decoder: decoder,
          name: 'c2.maker.hevc.decoder',
          dropped: 2,
          screenRate: 24.0,
          tries: 2,
        ));
      }
    });
  });

  group('the subtitles in the file', () {
    test('are listed by what they are', () async {
      media3.answers['listSubtitles'] = () => [
        {'kind': 'text', 'language': 'en'},
        {'kind': 'styled', 'language': null},
        {'kind': null, 'language': 'de'},
      ];
      final session = await open();

      expect(await session.listSubtitles(), [
        (kind: SubtitleKind.text, language: 'en'),
        (kind: SubtitleKind.styled, language: null),
        (kind: null, language: 'de'),
      ]);
    });

    test('are none where Media3 has nothing to say, so that they come from the server', () async {
      media3.answers['listSubtitles'] = () => throw PlatformException(code: 'gone');
      final session = await open();

      expect(await session.listSubtitles(), isEmpty);
    });

    test('are read for as long as somebody listens', () async {
      final session = await open();
      final pieces = session.readSubtitles(2);
      expect(media3.asked, isNot(contains('readSubtitles')));

      final came = <InnerPiece>[];
      final listening = pieces.listen(came.addAll);
      await pumpEventQueue();
      expect(media3.about('readSubtitles')['place'], 2);
      final id = media3.about('readSubtitles')['id']! as int;
      await media3.tell(id, 'subtitles', {
        'place': 2,
        'pieces': [
          {'header': '[Script Info]'},
          {'start': 1000000, 'end': 2500000, 'text': 'Hello', 'picture': null},
          {'start': 3000000, 'end': null, 'text': null, 'picture': Uint8List(3)},
          {'jump': 9000000},
          {'isMissing': true},
        ],
      });
      await media3.tell(id, 'subtitles', {'place': 1, 'pieces': const <Object?>[]});
      await pumpEventQueue();
      await listening.cancel();
      await pumpEventQueue();

      final [header as InnerHeader, words as InnerCue, picture as InnerCue, jump as InnerJump, gap] = came;
      expect(
        (words.start, words.end, words.text),
        (const Duration(seconds: 1), const Duration(milliseconds: 2500), 'Hello'),
      );
      expect((picture.start, picture.end, picture.picture?.length), (const Duration(seconds: 3), null, 3));
      expect((header.text, jump.to), ('[Script Info]', const Duration(seconds: 9)));
      expect(gap, isA<InnerGap>());
      expect(media3.about('leaveSubtitles')['place'], 2);
    });

    test('go on for whoever came last', () async {
      final session = await open();
      final first = session.readSubtitles(0).listen((_) {});
      session.readSubtitles(0).listen((_) {});
      await first.cancel();
      await pumpEventQueue();

      expect(media3.asked, isNot(contains('leaveSubtitles')));
    });

    test('are left alone once it is closed', () async {
      final session = await open();
      final listening = session.readSubtitles(0).listen((_) {});
      await session.close();
      media3.calls.clear();
      await listening.cancel();
      await pumpEventQueue();

      expect(media3.asked, isEmpty);
    });
  });

  group('the screen shows', () {
    const all = [VideoRangeType.dovi, VideoRangeType.hdr10, VideoRangeType.hlg];
    const without = [VideoRangeType.hdr10, VideoRangeType.hlg];
    for (final (video, colours, isDolbyVision, screen, shown) in [
      ('an ordinary film', null, false, all, (range: VideoRangeType.sdr, isConverted: false)),
      ('a film in HDR10', 'pq', false, all, (range: VideoRangeType.hdr10, isConverted: false)),
      ('a broadcast in HLG', 'hlg', false, all, (range: VideoRangeType.hlg, isConverted: false)),
      ('a film in Dolby Vision', 'pq', true, all, (range: VideoRangeType.dovi, isConverted: false)),
      ('the HDR10 in Dolby Vision', 'pq', true, without, (range: VideoRangeType.hdr10, isConverted: false)),
      ('HDR10 on an ordinary screen', 'pq', false, <VideoRangeType>[], (range: VideoRangeType.sdr, isConverted: true)),
    ]) {
      test('$video as ${shown.range}${shown.isConverted ? ', converted' : ''}', () {
        final facts = {'hasPicture': true, 'colours': colours, 'isDolbyVision': isDolbyVision, 'screen': screen};

        expect(findShownRange(facts), shown);
        expect(findShownRange({...facts, 'hasPicture': false}), isNull);
      });
    }
  });
}
