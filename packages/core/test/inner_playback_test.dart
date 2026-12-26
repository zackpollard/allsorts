import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'inner_subtitles_test.dart' show newPicture;
import 'pgs_file.dart';
import 'playback_test.dart' show FakeSession, TestContext, testCapabilities;
import 'styled_file.dart';

const _minute = Duration(minutes: 1);
const _text = 3;
const _disc = 4;
const _styled = 5;
const _pgs = 6;

/// Where they are among the subtitles of the file.
const _textPlace = 0;
const _styledPlace = 2;
const _pgsPlace = 3;
const _styledFile = '/Videos/item1/source1/Subtitles/$_styled/0/Stream.ass';
const _pgsFile = '/Videos/item1/source1/Subtitles/$_pgs/Stream.pgssub';

final _header = InnerHeader(String.fromCharCodes(newStyled(const [])));

final List<InnerTrack> _inside = [
  (kind: SubtitleKind.text, language: null),
  (kind: null, language: null),
  (kind: SubtitleKind.styled, language: 'da'),
  (kind: SubtitleKind.pictures, language: null),
];

/// Of a player that stands still as it begins to read them.
const _stopping = PlaybackCapabilities(
  containers: ['mp4'],
  video: [VideoSupport(codec: 'h264')],
  audioCodecs: ['aac'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
  stopsForSubtitles: true,
);

InnerCue _words(num start, num end, String text) => InnerCue(
  start: Duration(milliseconds: (start * 1000).round()),
  end: Duration(seconds: end.round()),
  text: text,
);

InnerCue _line(int order, num start, num end, String text) => _words(start, end, '$order,0,Default,,0,0,0,,$text');

InnerCue _picture(num start, int left) => newPicture(start, (file) {
  file
    ..compose(start, [newPlace(0, left: left)])
    ..colors({1: discWhite})
    ..picture(0, width: 2, height: 1, packed: const [1, 1, 0, 0])
    ..end();
});

extension on TestContext {
  FakeSession get session => player.sessions.last;

  /// What the player has read of its file.
  Future<void> read(int place, List<InnerPiece> pieces) async {
    session.inner[place]!.add(pieces);
    await settle();
  }

  String get words => sut.subtitle.value.main.text;
  String get secondWords => sut.subtitle.value.second.text;
  int? get picture => sut.subtitlePictures.value?.pictures.firstOrNull?.left;
  Iterable<String>? get styled => sut.styledSubtitles.value?.file.events.map((event) => event.text);

  /// What the server was asked to get out of the file.
  List<String> get askedFor => [
    for (final request in server.requests)
      if (request.uri.path.contains('/Subtitles/')) request.uri.path,
    ...files.asked,
  ];
}

void main() {
  Future<TestContext> newPlaying({
    int? subtitle,
    Duration from = _minute,
    bool isDirect = true,
    List<InnerTrack>? inside,
    Observable<SubtitleLook>? look,
    PlaybackCapabilities capabilities = testCapabilities,
  }) async {
    final ctx = TestContext(isDirect: isDirect, subtitleLook: look, capabilities: capabilities);
    ctx.player.inside = inside ?? _inside;
    await ctx.sut.start(ctx.item, from: from);
    if (subtitle != null) {
      await ctx.sut.selectSubtitle(subtitle);
      await ctx.settle();
    }
    return ctx;
  }

  test('nothing is read for those who have no subtitles on', () async {
    final ctx = await newPlaying();

    expect(ctx.session.inner, isEmpty);
  });

  test('words come out of the file, and nobody asks the server', () async {
    final ctx = await newPlaying(subtitle: _text);

    await ctx.read(_textPlace, [_words(59, 62, '<i>Now</i>'), _words(65, 67, 'Later')]);
    expect(ctx.words, 'Now');
    await ctx.sut.seekTo(const Duration(seconds: 66));
    await ctx.settle();

    expect(ctx.words, 'Later');
    expect(ctx.askedFor, isEmpty);
    expect(ctx.notices, isEmpty);
    expect(ctx.player.sessions, hasLength(1));
  });

  test('pictures come out of the file, and nobody asks the server', () async {
    final ctx = await newPlaying(subtitle: _pgs);

    await ctx.read(_pgsPlace, [_picture(58, 5), _picture(90, 9)]);
    expect(ctx.picture, 5);
    await ctx.sut.seekTo(const Duration(seconds: 91));
    await ctx.settle();

    expect(ctx.picture, 9);
    expect(ctx.askedFor, isEmpty);
    expect(ctx.sut.canShiftSubtitles, isTrue);
  });

  test('what comes in ahead of its time is shown on time', () async {
    final ctx = await newPlaying(subtitle: _text);
    await ctx.read(_textPlace, [_words(60.1, 62, 'Soon')]);
    expect(ctx.words, '');

    await Future<void>.delayed(const Duration(milliseconds: 160));

    expect(ctx.words, 'Soon');
  });

  test('two languages come out of the file side by side', () async {
    final ctx = await newPlaying(subtitle: _text);
    await ctx.sut.selectSecondSubtitle(_styled);
    await ctx.settle();

    await ctx.read(_textPlace, [_words(59, 62, 'Yes')]);
    await ctx.read(_styledPlace, [_header, _line(1, 59, 62, r'{\i1}Ja')]);

    expect((ctx.words, ctx.secondWords), ('Yes', 'Ja'));
    expect(ctx.askedFor, isEmpty);
  });

  test('the player is left alone once they are off, and once playback ends', () async {
    final ctx = await newPlaying(subtitle: _text);

    await ctx.sut.selectSubtitle(null);
    expect(ctx.session.log, contains('leaves subtitles $_textPlace'));
    await ctx.sut.selectSubtitle(_pgs);
    await ctx.settle();
    await ctx.sut.stop();

    expect(ctx.session.log, contains('leaves subtitles $_pgsPlace'));
  });

  group('the server gets them out', () {
    for (final (name, isDirect, inside) in [
      ('where the player hands out none', true, const <InnerTrack>[]),
      ('where it finds others than the server', true, [_inside.last]),
      ('of what it converts', false, null),
    ]) {
      test(name, () async {
        final ctx = await newPlaying(subtitle: _text, isDirect: isDirect, inside: inside);

        expect(ctx.words, 'Hello');
        expect(ctx.session.inner, isEmpty);
      });
    }

    test('where the player cannot do it after all, and it is not asked again', () async {
      final ctx = await newPlaying(subtitle: _text);

      ctx.session.inner[_textPlace]!.addError(const PlayerException('No decoder'));
      await ctx.settle();
      expect(ctx.words, 'Hello');
      expect(ctx.session.log, contains('leaves subtitles $_textPlace'));
      ctx.session.inner.clear();
      await ctx.sut.selectSubtitle(null);
      await ctx.sut.selectSubtitle(_text);
      await ctx.settle();

      expect(ctx.words, 'Hello');
      expect(ctx.session.inner, isEmpty);
    });

    test('where one of two languages is in a file of its own', () async {
      final ctx = TestContext();
      ctx.player.inside = [..._inside]..removeAt(_styledPlace);
      ctx.item.mediaSources.single.mediaStreams.firstWhere((stream) => stream.index == _styled).json['IsExternal'] =
          true;
      await ctx.sut.start(ctx.item, from: _minute);
      await ctx.sut.selectSubtitle(_text);
      await ctx.sut.selectSecondSubtitle(_styled);
      await ctx.settle();
      await ctx.read(_textPlace, [_words(59, 62, 'Yes')]);

      expect((ctx.words, ctx.secondWords), ('Yes', 'Hej'));
      expect(ctx.askedFor, ['/Videos/item1/source1/Subtitles/$_styled/0/Stream.js']);
    });
  });

  group('a player that stands still as it begins to read them', () {
    test('is left alone when the server has them already', () async {
      final ctx = await newPlaying(subtitle: _text, capabilities: _stopping);

      expect(ctx.words, 'Hello');
      expect(ctx.session.inner[_textPlace]!.hasListener, isFalse);
    });

    test('reads them until the server has them, without a word about it', () async {
      final ctx = await newPlaying(capabilities: _stopping);
      const path = 'GET /Videos/item1/source1/Subtitles/$_text/0/Stream.js';
      final ready = ctx.server.answers[path];
      final late = ctx.server.answers[path] = Completer<Object?>();

      await ctx.sut.selectSubtitle(_text);
      await ctx.read(_textPlace, [_words(59, 62, 'Now')]);
      expect((ctx.words, ctx.sut.subtitleWait.value), ('Now', null));
      late.complete(ready);
      await ctx.settle();

      expect(ctx.words, 'Hello');
      expect(ctx.session.log, contains('leaves subtitles $_textPlace'));
    });

    test('reads them at once when the server has none', () async {
      final ctx = await newPlaying(capabilities: _stopping);
      ctx.server.answers.remove('GET /Videos/item1/source1/Subtitles/$_text/0/Stream.js');

      await ctx.sut.selectSubtitle(_text);
      await ctx.read(_textPlace, [_words(59, 62, 'Now')]);

      expect((ctx.words, ctx.notices.length), ('Now', 0));
    });
  });

  group('the server is asked once for a language in a file of its own', () {
    for (final (name, first, isStopping, shift) in [
      ('while the player waits for it to get out the other one', _text, true, Duration.zero),
      ('while all of the styled ones are on their way', _styled, false, Duration.zero),
      ('where a shift needs all of the other one', _text, false, const Duration(seconds: 1)),
    ]) {
      test(name, () async {
        final (second, place) = first == _text ? (_styled, _styledPlace) : (_text, _textPlace);
        final ctx = TestContext(capabilities: isStopping ? _stopping : testCapabilities);
        ctx.player.inside = [..._inside]..removeAt(place);
        final streams = ctx.item.mediaSources.single.mediaStreams;
        streams.firstWhere((stream) => stream.index == second).json['IsExternal'] = true;
        final path = '/Videos/item1/source1/Subtitles/$first/0/Stream.js';
        ctx.server.answers['GET $path'] = Completer<Object?>();
        ctx.files.hold = (_) => Completer<void>().future;
        await ctx.sut.start(ctx.item, from: _minute);
        await ctx.sut.selectSubtitle(first);
        ctx.sut.setSubtitleOffset(shift);

        final done = ctx.sut.selectSecondSubtitle(second);
        await ctx.settle();
        await ctx.read(first == _text ? _textPlace : _styledPlace - 1, [_header]);
        await done;

        expect(ctx.askedFor.where((path) => path.contains('/$second/')), hasLength(1));
        expect(ctx.secondWords, isNotEmpty);
      });
    }
  });

  group('some that the player has read and no longer has', () {
    for (final (name, subtitle, place) in [('words', _text, _textPlace), ('pictures', _pgs, _pgsPlace)]) {
      test('come from the server, and what is there is shown until then: $name', () async {
        final ctx = await newPlaying();
        final hold = Completer<void>();
        ctx.files
          ..files[_pgsFile] = (PgsFile()..block(59, left: 8)).take()
          ..hold = (_) => hold.future;
        final path = 'GET /Videos/item1/source1/Subtitles/$_text/0/Stream.js';
        final ready = ctx.server.answers[path];
        final late = ctx.server.answers[path] = Completer<Object?>();
        await ctx.sut.selectSubtitle(subtitle);
        await ctx.settle();
        expect(ctx.askedFor, isEmpty);

        await ctx.read(place, [const InnerGap(), if (subtitle == _text) _words(59, 62, 'Now') else _picture(58, 5)]);
        expect((ctx.words, ctx.picture), subtitle == _text ? ('Now', null) : ('', 5));
        expect(ctx.askedFor, hasLength(1));
        hold.complete();
        late.complete(ready);
        await ctx.settle();

        expect((ctx.words, ctx.picture), subtitle == _text ? ('Hello', null) : ('', 8));
        expect(ctx.session.log, contains('leaves subtitles $place'));
      });
    }
  });

  test('those of a DVD stay with the server', () async {
    final ctx = await newPlaying(subtitle: _disc);

    expect(ctx.player.sessions.last.inner, isEmpty);
    expect(ctx.player.sessions, hasLength(2));
  });

  group('styled ones', () {
    test('look as in the file from the first line on, and make room for all of them', () async {
      final ctx = await newPlaying();
      final hold = Completer<void>();
      ctx.files
        ..files[_styledFile] = newStyled(['Long before', 'Now'])
        ..hold = (_) => hold.future;
      await ctx.sut.selectSubtitle(_styled);
      await ctx.settle();

      await ctx.read(_styledPlace, [_header, _line(2, 59, 62, 'Now')]);
      expect(ctx.styled, ['Now']);
      expect(ctx.words, '');
      hold.complete();
      await ctx.settle();

      expect(ctx.styled, ['Long before', 'Now']);
      expect(ctx.session.log, contains('leaves subtitles $_styledPlace'));
      expect(ctx.notices, isEmpty);
    });

    test('get each of their fonts only once', () async {
      const font = '/Videos/item1/source1/Attachments/7';
      final ctx = TestContext(
        attachments: [
          {'Index': 7, 'FileName': 'arial.ttf', 'MimeType': 'application/x-truetype-font', 'DeliveryUrl': font},
        ],
      );
      final hold = Completer<void>();
      ctx.player.inside = _inside;
      ctx.files
        ..files[_styledFile] = newStyled(['Now'])
        ..files[font] = newFont(family: 'Arial')
        ..hold = (path) => path == _styledFile ? hold.future : null;
      await ctx.sut.start(ctx.item, from: _minute);
      await ctx.sut.selectSubtitle(_styled);
      await ctx.settle();

      await ctx.read(_styledPlace, [_header, _line(1, 59, 62, 'Now')]);
      final before = ctx.sut.styledSubtitles.value!;
      hold.complete();
      await ctx.settle();

      final after = ctx.sut.styledSubtitles.value!;
      expect(after, isNot(before));
      expect(after.fonts.value, before.fonts.value);
      expect(after.fonts.value, hasLength(1));
      expect(ctx.files.asked.where((path) => path == font), hasLength(1));
    });

    test('go on out of the file where the server fails, without a word about it', () async {
      final ctx = await newPlaying(subtitle: _styled);

      await ctx.read(_styledPlace, [_header, _line(1, 59, 62, 'Now')]);
      await ctx.read(_styledPlace, [_line(2, 61, 62, 'Next')]);

      expect(ctx.styled, ['Now', 'Next']);
      expect(ctx.notices, isEmpty);
      expect(ctx.sut.areSubtitlesStyled, isTrue);
      expect(ctx.session.log, isNot(contains('leaves subtitles $_styledPlace')));
    });

    test('that are more than a TV can hold still come out of the file', () async {
      final ctx = await newPlaying();
      ctx.files.failure = const FileTooLarge();
      await ctx.sut.selectSubtitle(_styled);
      await ctx.settle();

      await ctx.read(_styledPlace, [_header, _line(1, 59, 62, 'Now')]);

      expect(ctx.styled, ['Now']);
      expect(ctx.notices, isEmpty);
      expect(ctx.sut.canShiftSubtitles, isTrue);
    });

    test('are words in the look of the person, out of the file as well', () async {
      final ctx = await newPlaying(subtitle: _styled, look: Observable(SubtitleLook.own));

      await ctx.read(_styledPlace, [_header, _line(1, 59, 62, r'{\i1}Now')]);

      expect(ctx.words, 'Now');
      expect(ctx.styled, isNull);
      expect(ctx.askedFor, isEmpty);
    });
  });

  group('a shift', () {
    test('has the server give all of them, and nothing is gone until then', () async {
      final ctx = await newPlaying(subtitle: _text);
      await ctx.read(_textPlace, [_words(59, 62, 'Out of the file')]);

      ctx.sut.setSubtitleOffset(const Duration(seconds: 1));
      expect(ctx.words, 'Out of the file');
      await ctx.settle();

      expect(ctx.words, 'Hello');
      expect(ctx.session.log, contains('leaves subtitles $_textPlace'));
    });

    test('works with what the player has read while the server has nothing', () async {
      final ctx = await newPlaying(subtitle: _pgs);
      await ctx.read(_pgsPlace, [_picture(58, 5), _picture(61, 6)]);
      ctx.files.failure = const ServerUnreachable('No answer');

      ctx.sut.setSubtitleOffset(const Duration(seconds: 1));
      await ctx.settle();

      expect(ctx.picture, 6);
      expect(ctx.notices, isEmpty);
    });

    test('that was made for this film before counts from the start', () async {
      final shifts = SubtitleShifts(MemoryStore());
      final ctx = TestContext(shifts: shifts);
      final source = ctx.item.mediaSources.single;
      shifts.keep(source, source.mediaStreams.firstWhere((stream) => stream.index == _pgs), const Duration(seconds: 1));
      ctx.player.inside = _inside;
      ctx.files.files[_pgsFile] = (PgsFile()..block(61, left: 8)).take();
      await ctx.sut.start(ctx.item, from: _minute);

      await ctx.sut.selectSubtitle(_pgs);
      await ctx.settle();

      expect(ctx.picture, 8);
    });
  });
}
