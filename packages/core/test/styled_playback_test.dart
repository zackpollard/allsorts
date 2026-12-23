import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'playback_test.dart' show TestContext;
import 'styled_file.dart';

const _minute = Duration(minutes: 1);
const _styled = 5;
const _subtitles = '/Videos/item1/source1/Subtitles/$_styled/0/Stream.ass';
const _fonts = '/Videos/item1/source1/Attachments/';

Map<String, Object?> _newAttachment(int index, String name, {String kind = 'application/x-truetype-font'}) => {
  'Index': index,
  'FileName': name,
  'MimeType': kind,
  'DeliveryUrl': '$_fonts$index',
};

void main() {
  Future<TestContext> newPlaying({
    Observable<SubtitleLook>? look,
    Uint8List? file,
    bool hasFile = true,
    List<Map<String, Object?>> attachments = const [],
    Map<int, Uint8List> fonts = const {},
    Map<String, Object?> video = const {'Codec': 'h264'},
    bool isWhole = false,
  }) async {
    final ctx = TestContext(subtitleLook: look, attachments: attachments, video: video);
    ctx.files.isWhole = isWhole;
    if (hasFile) {
      ctx.files.files[_subtitles] =
          file ?? newStyled(['Hej'], styles: ['Style: Default,First,40', 'Style: B,Second,40']);
    }
    for (final MapEntry(key: index, value: font) in fonts.entries) {
      ctx.files.files['$_fonts$index'] = font;
    }
    await ctx.sut.start(ctx.item, from: _minute);
    return ctx;
  }

  Future<StyledSubtitles?> show(TestContext ctx) async {
    await ctx.sut.selectSubtitle(_styled);
    await ctx.settle();
    return ctx.sut.styledSubtitles.value;
  }

  Future<StyledSubtitles> load(TestContext ctx, {Duration fontPatience = styledFontPatience}) => StyledSubtitles.load(
    ctx.server.client(),
    ctx.files,
    itemId: 'item1',
    source: ctx.item.mediaSources.single,
    index: _styled,
    logger: ctx.logger,
    fontPatience: fontPatience,
  );

  test('shows them as the file has them, without touching the video', () async {
    final ctx = await newPlaying();

    final shown = await show(ctx);

    expect(shown?.file.events.single.text, 'Hej');
    expect((ctx.sut.areSubtitlesStyled, ctx.sut.subtitle.value.isEmpty), (true, true));
    expect(ctx.player.sessions, hasLength(1));
    expect(ctx.notices, isEmpty);

    await ctx.sut.selectSubtitle(null);
    expect((ctx.sut.styledSubtitles.value, ctx.sut.areSubtitlesStyled), (null, false));
  });

  test('reads a large file, which is done beside everything else', () async {
    final ctx = await newPlaying(file: newStyled(List.filled(2000, 'A line like all others')));
    // Real connections cannot be handed to another isolate either.
    final connection = ReceivePort();
    addTearDown(connection.close);
    ctx.files.onRead = () => expect(connection.sendPort, isNotNull);

    expect((await show(ctx))?.file.events, hasLength(2000));
  });

  for (final (name, video, color) in [
    ('has those of HD', {'ColorSpace': 'bt709'}, 0xFF1900),
    ('is large and says nothing', {'Width': 1920, 'Height': 800}, 0xFF1900),
    ('is small and says nothing', {'Width': 720, 'Height': 576}, 0xFF0000),
    ('has those of HDR', {'Width': 3840, 'Height': 2160, 'ColorSpace': 'bt2020nc'}, 0xFF0000),
  ]) {
    test('fits the colours to a video that $name', () async {
      final ctx = await newPlaying(
        video: {'Codec': 'h264', ...video},
        file: newStyled(['Hej'], styles: ['Style: Default,First,40,&H000000FF']),
      );

      final file = (await show(ctx))!.file;

      expect(file.styleOf(file.events.single).colors.first, color);
    });
  }

  test('does not fetch them again when they come back on', () async {
    final ctx = await newPlaying();
    final first = await show(ctx);
    await ctx.sut.selectSubtitle(3);
    ctx.files.reads.clear();

    expect(await show(ctx), first);
    expect(ctx.files.reads, isEmpty);
  });

  test('fetches those that get the number of others', () async {
    final ctx = await newPlaying();
    final first = await show(ctx);
    final json = ctx.item.mediaSources.single.json;
    // A file that is added beside the video comes before all others. The one of before has become the sixth.
    final streams = [
      {'Type': 'Subtitle', 'Index': 0, 'Codec': 'subrip', 'IsExternal': true, 'Path': '/films/new.srt'},
      for (final stream in json['MediaStreams']! as List<Map<String, Object?>>)
        {
          ...stream,
          'Index': (stream['Index']! as int) + 1,
          if (stream['Index'] == 4) ...{'Codec': 'ass', 'IsTextSubtitleStream': true},
        },
    ];
    ctx.sut.updateItem(
      BaseItemDto({
        ...ctx.item.json,
        'MediaSources': [
          {...json, 'MediaStreams': streams},
        ],
      }),
    );
    expect(ctx.sut.state.value.subtitleIndex, _styled + 1);

    ctx.files.files[_subtitles] = newStyled(['Ho']);
    final other = await show(ctx);
    expect(other?.file.events.single.text, 'Ho');
    expect(other, isNot(first));
  });

  for (final (name, file) in [
    ('is not there', null),
    ('is damaged', Uint8List.fromList('<html></html>'.codeUnits)),
    ('has nothing in it', newStyled([])),
  ]) {
    test('shows the words alone when the file $name, without a word about it', () async {
      final ctx = await newPlaying(hasFile: file != null, file: file);

      expect(await show(ctx), isNull);

      expect(ctx.sut.subtitle.value.main.text, 'Hej');
      expect(ctx.notices, isEmpty);
    });
  }

  test('changes to the look of the person and back at once', () async {
    final look = Observable(SubtitleLook.own);
    final ctx = await newPlaying(look: look);
    expect(await show(ctx), isNull);
    expect(ctx.sut.subtitle.value.main.text, 'Hej');
    expect(ctx.files.reads, isEmpty);

    look.value = SubtitleLook.asMade;
    await ctx.settle();
    expect((ctx.sut.styledSubtitles.value != null, ctx.sut.subtitle.value.isEmpty), (true, true));

    look.value = SubtitleLook.own;
    await ctx.settle();
    expect((ctx.sut.styledSubtitles.value, ctx.sut.subtitle.value.main.text), (null, 'Hej'));
  });

  for (final (name, part) in [('lines', '/Subtitles/'), ('fonts', '/Attachments/')]) {
    test('keeps the look of the person when the $name of the other one only come in after it was chosen', () async {
      final look = Observable(SubtitleLook.asMade);
      final ctx = await newPlaying(
        look: look,
        attachments: [_newAttachment(1, 'first.ttf')],
        fonts: {1: newFont(family: 'First')},
      );
      final hold = Completer<void>();
      ctx.files.hold = (path) => path.contains(part) ? hold.future : null;
      unawaited(ctx.sut.selectSubtitle(_styled));
      await ctx.settle();

      look.value = SubtitleLook.own;
      await ctx.settle();
      hold.complete();
      await ctx.settle();

      expect((ctx.sut.styledSubtitles.value, ctx.sut.subtitle.value.main.text), (null, 'Hej'));

      look.value = SubtitleLook.asMade;
      await ctx.settle();
      expect((ctx.sut.styledSubtitles.value != null, ctx.sut.subtitle.value.isEmpty), (true, true));
    });
  }

  test('has a second language at the top, away from what the file has at the bottom', () async {
    final ctx = await newPlaying();
    await show(ctx);

    await ctx.sut.selectSecondSubtitle(3);
    await ctx.settle();

    final SubtitleText(:main, :top, :second) = ctx.sut.subtitle.value;
    expect((main.text, top.text, second.text), ('', 'Hello', ''));
    expect(ctx.sut.styledSubtitles.value, isNotNull);
  });

  test('lets the second language be plain', () async {
    final ctx = await newPlaying();
    await ctx.sut.selectSubtitle(3);

    await ctx.sut.selectSecondSubtitle(_styled);
    await ctx.settle();

    expect(ctx.sut.styledSubtitles.value, isNull);
    expect((ctx.sut.subtitle.value.main.text, ctx.sut.subtitle.value.second.text), ('Hello', 'Hej'));
  });

  for (final (name, isWhole) in [('in parts', false), ('only whole', true)]) {
    test('leaves it to the server to draw what is more than a TV can hold and comes $name', () async {
      final ctx = await newPlaying(file: newStyled([...List.filled(3000, 'x' * 10000)]), isWhole: isWhole);
      expect(ctx.files.files[_subtitles]!.length, inExclusiveRange(styledFileBytes, wholeFileLimit));

      expect(await show(ctx), isNull);

      expect(ctx.server.to('/Videos/item1/source1/Subtitles/$_styled/0/Stream.js'), isEmpty);
      expect(ctx.sut.subtitle.value.isEmpty, isTrue);
      expect(ctx.notices, [PlaybackNotice.subtitlesFailed]);
      expect(ctx.sut.canDrawInSubtitles, isTrue);

      await ctx.sut.selectSubtitle(3);
      expect((ctx.sut.canDrawInSubtitles, ctx.sut.subtitle.value.main.text), (false, 'Hello'));
    });
  }

  group('The fonts', () {
    final attachments = [
      _newAttachment(1, 'cover.jpg', kind: 'image/jpeg'),
      _newAttachment(2, 'unrelated.ttf'),
      _newAttachment(3, 'first.ttf'),
      _newAttachment(4, 'more.otf', kind: 'application/octet-stream'),
    ];
    Uint8List newFile(List<String> families) =>
        newStyled([for (final family in families) '{\\fn$family}x'], styles: ['Style: Default,First,40']);

    List<int> asked(TestContext ctx) => [
      for (final part in ctx.files.asked)
        if (part.contains('/Attachments/')) int.parse(part.split('/').last),
    ];

    test('come from the video, those with a fitting name first and no more than needed', () async {
      final ctx = await newPlaying(
        file: newFile(['First']),
        attachments: attachments,
        fonts: {3: newFont(family: 'First')},
      );

      final shown = await show(ctx);

      expect(shown?.fonts.value.single.families, {'first'});
      expect(asked(ctx), [3]);
    });

    test('are looked for in all files when no name tells', () async {
      final ctx = await newPlaying(
        file: newFile(['Second']),
        attachments: attachments,
        fonts: {
          2: newFont(family: 'Unrelated'),
          3: newFont(family: 'First'),
          4: newCollection([newFont(family: 'Other'), newFont(family: 'Second')]),
        },
      );

      final shown = await show(ctx);

      expect(shown?.fonts.value.expand((face) => face.families), ['first', 'second']);
      expect(asked(ctx), [3, 2, 4]);
    });

    test('are done without when they are missing or damaged', () async {
      final ctx = await newPlaying(file: newFile(['Second']), attachments: attachments, fonts: {3: Uint8List(400)});

      final shown = await show(ctx);

      expect(shown?.file.events, hasLength(1));
      expect(shown?.fonts.value, isEmpty);
      expect(ctx.notices, isEmpty);
    });

    test('are kept only once, and only so many', () async {
      final ctx = await newPlaying(
        file: newFile(['First', 'Second']),
        attachments: [for (var i = 1; i <= 4; i++) _newAttachment(i, 'first$i.ttf')],
        fonts: {
          1: newFont(family: 'First'),
          2: newFont(family: 'First'),
          3: newFont(family: 'First', weight: 700, filling: 20 << 20),
          4: newFont(family: 'First', weight: 900, filling: 20 << 20),
        },
      );

      final shown = await show(ctx);

      expect(shown?.fonts.value.map((face) => face.weight), [400, 700]);
    });

    test('are passed over when one alone is more than a video may bring', () async {
      final ctx = await newPlaying(
        file: newFile(['First', 'Second']),
        attachments: attachments,
        fonts: {
          3: newFont(family: 'First', filling: styledFontBytes),
          4: newFont(family: 'Second'),
        },
        isWhole: true,
      );

      final shown = await show(ctx);

      expect(shown?.fonts.value.single.families, {'second'});
      expect(ctx.logger.notes, contains(contains('FileTooLarge')));
    });

    test('do not keep the subtitles waiting for ever', () async {
      final ctx = await newPlaying(
        file: newFile(['First']),
        attachments: attachments,
        fonts: {3: newFont(family: 'First')},
      );
      final hold = Completer<void>();
      ctx.files.hold = (path) => path.contains('/Attachments/') ? hold.future : null;

      final sut = await load(ctx, fontPatience: Duration.zero);
      expect(sut.fonts.value, isEmpty);

      hold.complete();
      await ctx.settle();
      expect(sut.fonts.value, hasLength(1));
    });
  });

  test('asks for the old kind when a file beside the video is of that', () async {
    final ctx = TestContext();
    final stream = ctx.item.mediaSources.single.mediaStreams.firstWhere((stream) => stream.index == _styled);
    stream.json['Path'] = '/films/Film.da.SSA';
    ctx.files.files['/Videos/item1/source1/Subtitles/$_styled/0/Stream.ssa'] = newStyled(['Hej']);

    final sut = await load(ctx);

    expect(sut.file.events, hasLength(1));
  });

  test('knows where the video is between two words of the player', () async {
    final ctx = await newPlaying();
    await show(ctx);
    ctx.now = ctx.now.add(const Duration(milliseconds: 200));

    expect(ctx.sut.clock.position, _minute + const Duration(milliseconds: 200));

    await ctx.sut.togglePause();
    await ctx.settle();
    ctx.now = ctx.now.add(const Duration(milliseconds: 200));
    expect(ctx.sut.clock.pace, 0);
  });
}
