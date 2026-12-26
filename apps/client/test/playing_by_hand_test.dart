import 'package:client/components/button_tiles.dart';
import 'package:client/components/line_mouse.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/row_pull.dart';
import 'package:client/components/sheet.dart';
import 'package:client/components/volume.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/music/album_screen.dart';
import 'package:client/screens/music/cover.dart';
import 'package:client/screens/music/lyrics_panel.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/music/queue_panel.dart';
import 'package:client/screens/music/song_list.dart';
import 'package:client/screens/music/transport.dart';
import 'package:client/screens/player/hand_buttons.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);
const _small = Size(360, 640);
const _smallEdges = EdgeInsets.only(top: 24, bottom: 24);

final _cover = find.descendant(of: find.byType(NowPlayingScreen), matching: find.byType(Cover));

/// Words for song one.
final _lyrics = <String, Object?>{
  'GET /Items/s1': newSong(1, extra: {'HasLyrics': true}),
  'GET /Audio/s1/Lyrics': {
    'Lyrics': [
      for (var i = 0; i < 30; i++) {'Text': 'Line $i', 'Start': Duration(seconds: 5 * i).inTicks},
    ],
  },
};

Map<String, Object?> _newBook({int chapters = 3, int number = 1}) => newSong(
  number,
  extra: {
    'Type': 'AudioBook',
    'Album': 'Song $number',
    'Chapters': [
      for (var i = 0; i < chapters; i++) {'Name': 'Part ${i + 1}', 'StartPositionTicks': Duration(minutes: i).inTicks},
    ],
  },
);

const _longName = "The Hitchhiker's Guide to the Galaxy, part 1";

/// A book in several files, with all that such a page can have.
final _longBook = _newBook()..addAll({'Name': _longName, 'AlbumArtist': 'Douglas Adams', 'ProductionYear': 1979});

/// A film, of which the sound alone is played.
final _film = <String, Object?>{
  'GET /Items/m1': newFilm(
    1,
    extra: {'Name': _longName, 'MediaType': 'Video', 'Chapters': _newBook()['Chapters'], 'MediaSources': _filmFiles},
  ),
  'POST /Items/m1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': _filmFiles},
};

final _filmFiles = <Map<String, Object?>>[
  {
    'Id': 'source1',
    'Protocol': 'File',
    'Container': 'mkv',
    'RunTimeTicks': const Duration(minutes: 90).inTicks,
    'SupportsDirectPlay': true,
    'MediaStreams': [
      {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
      {'Type': 'Audio', 'Index': 1, 'Codec': 'aac'},
    ],
  },
];

/// Everything to press but the lines of the lyrics is on the glass, and nothing runs out.
void _expectAllInSight(WidgetTester tester, {required Size phone, required EdgeInsets edges}) {
  expectTargets(tester);
  final screen = edges.deflateRect(Offset.zero & phone).inflate(1);
  for (final button in _aroundWords.evaluate()) {
    final place = tester.getRect(find.byElementPredicate((element) => element == button));
    expect(screen.expandToInclude(place), screen, reason: '$place is out of sight');
  }
}

/// Plays some songs on a phone, with the page for that open.
Future<TestContext> _listen(
  WidgetTester tester, {
  int songs = 3,
  Size? phone = _phone,
  EdgeInsets edges = _edges,
  double textScale = 1,
  Map<String, Object?> answers = const {},
  Map<String, Object?> extra = const {},
}) async {
  final ctx = TestContext(tester, MusicServer(songs: songs, answers: answers).all());
  await ctx.start(phone: phone, edges: edges, textScale: textScale);
  if (answers['GET /Items/m1'] case final Map<String, Object?> film) {
    await ctx.session.music.playAll([BaseItemDto(film).asSound]);
    await ctx.settle();
  } else {
    await ctx.playSongs(songs, extra: extra);
  }
  return ctx;
}

/// The button with this name for screen readers, on the page or its sheet.
Finder _button(String key) => find.bySemanticsLabel(t(key)).last;

Future<void> _tap(TestContext ctx, Finder what) async {
  await ctx.fingers.tap(ctx.tester.getCenter(what));
  await ctx.settle();
}

/// Everything to press but the words themselves.
final _aroundWords = find.byElementPredicate(
  (element) => element.widget is Pressable && element.findAncestorWidgetOfExactType<LyricsPanel>() == null,
);

Future<void> _openQueue(TestContext ctx) async {
  await _tap(ctx, find.widgetWithText(ButtonTile, t('queue')));
  expect(find.byType(QueuePanel), findsOneWidget);
}

/// The names in the queue, as the player has it.
List<String> _queue(TestContext ctx) => [
  for (final entry in ctx.session.player.queue.state.value.entries) entry.item.name!.substring(5),
];

/// The same as the sheet shows it.
List<String> _shown(WidgetTester tester) => [
  for (final row in tester.widgetList<SongRow>(find.byType(SongRow)).where((row) => !row.isLifted))
    row.song!.name!.substring(5),
];

Finder _row(int song) => find.ancestor(
  of: find.descendant(of: find.byType(QueuePanel), matching: find.text('Song $song')),
  matching: find.byType(Pressable),
);

Offset _gripOf(WidgetTester tester, int song) =>
    tester.getCenter(find.descendant(of: _row(song), matching: find.byType(RowGrip)));

/// Someone else who decides about the queue.
class _Leader extends Fake implements PlaybackDirector {
  final asked = <String>[];

  @override
  Future<void> remove(String id) async => asked.add('remove');

  @override
  Future<void> move(String id, int to) async => asked.add('move $to');
}

void main() {
  group('everything has its place and room for a finger', () {
    for (final (name, phone, edges) in const [
      ('a phone', _phone, _edges),
      ('a small phone', _small, _smallEdges),
      ('a long phone', Size(360, 780), _smallEdges),
      ('a phone on its side', Size(844, 390), EdgeInsets.fromLTRB(59, 0, 59, 21)),
      ('a small phone on its side', Size(640, 360), EdgeInsets.only(bottom: 24)),
      ('the smallest one on its side', Size(568, 320), EdgeInsets.zero),
      ('half of a tablet', Size(600, 700), EdgeInsets.zero),
      ('a tablet', Size(820, 1180), EdgeInsets.only(top: 24, bottom: 20)),
      ('a tablet on its side', Size(1180, 820), EdgeInsets.only(top: 24, bottom: 20)),
      ('the smallest there is', Size(320, 480), EdgeInsets.zero),
    ]) {
      for (final (what, answers) in [
        ('a song', const <String, Object?>{}),
        ('words', _lyrics),
        ('a book', {'GET /Items/s1': _newBook()}),
        ('a book with a long name', {'GET /Items/s1': _longBook}),
        ('the sound of a film', _film),
      ]) {
        for (final textScale in [1.0, 1.3, 2.0]) {
          testWidgets('on $name, for $what with texts of ${(textScale * 100).round()} %', (tester) async {
            final ctx = await _listen(tester, phone: phone, edges: edges, textScale: textScale, answers: answers);
            await _tap(ctx, _button('pause'));

            expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
            _expectAllInSight(tester, phone: phone, edges: edges);
            await ctx.finish();
          });
        }
      }
    }
  });

  testWidgets('the cover has what the rest leaves, and at least 120 on a small phone', (tester) async {
    final ctx = await _listen(tester, phone: _small, edges: _smallEdges);

    expect(tester.getSize(_cover).width, greaterThanOrEqualTo(120));
    expect(tester.getRect(_cover).bottom, lessThan(tester.getRect(find.text('Song 1')).top));
    await ctx.finish();
  });

  testWidgets('leaves a finger some of the line beside long times in large texts', (tester) async {
    for (final phone in const [_small, Size(320, 480)]) {
      final ctx = await _listen(tester, phone: phone, edges: EdgeInsets.zero, textScale: 2, answers: _film);

      expect(tester.getSize(find.byType(LineMouse)).width, greaterThanOrEqualTo(72));
      await ctx.finish();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a screen reader hears where the song is, and goes along it in steps', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await _listen(tester);
    final player = ctx.platform.player.sessions.last..position = const Duration(seconds: 65);
    await ctx.settle(const Duration(seconds: 1));

    final line = find.semantics.byLabel('Place in the song');
    expect(line.evaluate().single.value, '1:05');
    expect(line.evaluate().single.increasedValue, '1:15');
    tester.semantics.increase(line);
    await ctx.settle(const Duration(seconds: 1));

    expect(player.log.last, startsWith('seek'));
    semantics.dispose();
    await ctx.finish();
  });

  testWidgets('pause is white for a finger, and where the keys are for those', (tester) async {
    final ctx = await _listen(tester);
    Color? ground() {
      final circle = find.ancestor(of: find.byIcon(AppIcons.pause), matching: find.byType(DecoratedBox)).first;
      return (tester.widget<DecoratedBox>(circle).decoration as BoxDecoration).color;
    }

    await ctx.press([down]);
    expect(ground(), isNot(Palette.focus));

    ctx.services.hands!.useFinger();
    await ctx.settle();

    expect(ground(), Palette.focus);
    await ctx.finish();
  });

  testWidgets('keys go down to the tiles, and back to the line', (tester) async {
    final ctx = await _listen(tester);

    await ctx.press([down, right, select]);
    expect(find.byType(QueuePanel), findsOneWidget);
    await ctx.back();
    await ctx.press([up, up, right]);

    expect(ctx.playing.log.last, startsWith('seek'));
    await ctx.finish();
  });

  testWidgets('a finger pulls it down, and the arrow points there', (tester) async {
    final ctx = await _listen(tester);
    expect(find.descendant(of: find.byType(BackArrow), matching: find.byIcon(AppIcons.down)), findsOneWidget);

    await ctx.fingers.pull(tester.getCenter(_cover), tester.getCenter(_cover) + const Offset(0, 400));
    await ctx.settle();

    expect(find.byType(NowPlayingScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('a small window has how loud it is beside the way to other devices', (tester) async {
    for (final window in const [Size(480, 700), Size(640, 360), Size(582, 327), Size(569, 320)]) {
      final ctx = TestContext(tester, MusicServer().all());
      await ctx.start(window: window);
      await ctx.playSongs(1);

      final volume = tester.getRect(find.byType(VolumeControl));
      expect(volume.right, lessThanOrEqualTo(window.width));
      expect(volume.bottom, lessThan(tester.getRect(find.byType(TransportRow)).top));
      await ctx.finish();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('says why there is no sound, on small pages with large texts too', (tester) async {
    for (final (phone, textScale) in const [
      (_phone, 1.0),
      (_small, 2.0),
      (Size(640, 360), 2.0),
      (Size(568, 320), 2.0),
    ]) {
      final ctx = await _listen(
        tester,
        songs: 1,
        phone: phone,
        edges: EdgeInsets.zero,
        textScale: textScale,
        answers: const {'POST /Items/s1/PlaybackInfo': 500},
      );
      await ctx.settle();

      expect(find.text("This can't be played"), findsOneWidget);
      _expectAllInSight(tester, phone: phone, edges: EdgeInsets.zero);
      await ctx.finish();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('has words below its signs where the longest name leaves room for them, whatever this one is', (
    tester,
  ) async {
    const lying = (Size(844, 390), EdgeInsets.fromLTRB(59, 0, 59, 21));
    for (final ((phone, edges), textScale, answers, hasWords) in [
      ((_phone, _edges), 1.0, {'GET /Items/s1': _longBook}, true),
      ((_phone, _edges), 1.3, {'GET /Items/s1': _longBook}, true),
      ((_phone, _edges), 2.0, {'GET /Items/s1': _longBook}, false),
      ((_phone, _edges), 2.0, {'GET /Items/s1': _newBook()}, false),
      ((_phone, _edges), 2.0, const <String, Object?>{}, true),
      (lying, 1.3, const <String, Object?>{}, true),
      (lying, 2.0, const <String, Object?>{}, false),
    ]) {
      // A book in one file has one thing less to do with it.
      final songs = answers.isEmpty ? 3 : 2;
      final ctx = await _listen(
        tester,
        songs: songs,
        phone: phone,
        edges: edges,
        textScale: textScale,
        answers: answers,
      );

      expect(find.text(t('more')), hasWords ? findsOneWidget : findsNothing, reason: '$phone $textScale $answers');
      expect(find.bySemanticsLabel(t('more')), findsOneWidget);
      await ctx.finish();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the heart marks the song', (tester) async {
    final ctx = await _listen(tester, answers: {'POST /UserFavoriteItems/s1': <String, Object?>{}});

    await _tap(ctx, _button('favorite_add'));

    expect(ctx.session.music.song.value!.isFavorite, isTrue);
    expect(find.bySemanticsLabel(t('favorite_remove')), findsOneWidget);
    await ctx.finish();
  });

  group('words', () {
    testWidgets('take the place of the cover, which gets small above them', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics);
      expect(tester.getSize(_cover).width, lessThan(80));
      expect(find.byType(LyricsPanel), findsOneWidget);

      await _tap(ctx, find.widgetWithText(ButtonTile, t('lyrics')));

      expect(find.byType(LyricsPanel), findsNothing);
      expect(tester.getSize(_cover).width, greaterThan(200));
      await ctx.finish();
    });

    testWidgets('are sung from the one under the finger', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics);

      await _tap(ctx, find.text('Line 2'));

      expect(ctx.playing.log, contains('seek 10'));
      await ctx.finish();
    });

    testWidgets('wait while someone reads on, and follow the song again later', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics);
      final panel = tester.getRect(find.byType(LyricsPanel));

      await ctx.fingers.pull(panel.center, panel.center - const Offset(0, 180));
      await ctx.settle(const Duration(seconds: 1));
      expect(find.text('Line 0').hitTestable(), findsNothing);
      expect(find.byType(NowPlayingScreen), findsOneWidget);

      await ctx.settle(lyricsReturnDelay);
      expect(find.text('Line 0').hitTestable(), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('that are not there leave their button in its place, with nothing to do', (tester) async {
      final ctx = await _listen(tester);

      await _tap(ctx, find.widgetWithText(ButtonTile, t('lyrics_none_word')));

      expect(find.byType(LyricsPanel), findsNothing);
      expect(ctx.session.preferences.isShowingLyrics.value, isTrue);
      await ctx.finish();
    });
  });

  group('the queue', () {
    testWidgets('is a sheet that is no higher than its songs, and plays what is tapped', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);
      expect(find.byType(SheetPage), findsOneWidget);
      expect(tester.getRect(find.byType(QueuePanel)).top, greaterThan(300));
      expect(find.text('3 songs, 9m'), findsOneWidget);
      expectTargets(tester);

      await _tap(ctx, _row(3));

      expect(ctx.session.music.song.value!.id, 's3');
      expect(find.byType(QueuePanel), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a song pulled to another place, which the player hears of only then', (tester) async {
      final ctx = await _listen(tester, songs: 5);
      await _openQueue(ctx);

      await ctx.fingers.pull(
        _gripOf(tester, 2),
        _gripOf(tester, 4),
        meanwhile: () async {
          expect(tester.widgetList<SongRow>(find.byType(SongRow)).where((row) => row.isLifted), hasLength(1));
          expect(_queue(ctx), ['1', '2', '3', '4', '5']);
        },
      );
      await ctx.settle();

      expect(_queue(ctx), ['1', '3', '4', '2', '5']);
      expect(_shown(tester), ['1', '3', '4', '2', '5']);
      expect(ctx.session.music.song.value!.id, 's1');
      expect(ctx.platform.player.sessions, hasLength(1), reason: 'the song goes on');
      await ctx.finish();
    });

    testWidgets('keeps the song under the finger when the next one begins meanwhile', (tester) async {
      final ctx = await _listen(tester, songs: 5);
      await _openQueue(ctx);

      await ctx.fingers.pull(
        _gripOf(tester, 5),
        _gripOf(tester, 3),
        meanwhile: () async {
          await ctx.session.player.next();
          await ctx.settle();
          expect(tester.widgetList<SongRow>(find.byType(SongRow)).where((row) => row.isLifted).single.song!.id, 's5');
        },
      );
      await ctx.settle();

      expect(_queue(ctx), ['1', '2', '5', '3', '4']);
      expect(ctx.session.music.song.value!.id, 's2');
      await ctx.finish();
    });

    testWidgets('puts a song back whose finger was taken away', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);
      final hand = await ctx.fingers.touch(_gripOf(tester, 2));
      await hand.moveBy(const Offset(0, 60));
      await tester.pump();

      await hand.cancel();
      await ctx.settle();

      expect(_queue(ctx), ['1', '2', '3']);
      expect(_shown(tester), ['1', '2', '3']);
      await ctx.finish();
    });

    testWidgets('lets a finger take a song out, with a word to undo it for a while', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);

      await ctx.fingers.pull(
        tester.getCenter(find.text('Song 2')),
        tester.getCenter(find.text('Song 2')) - const Offset(220, 0),
      );
      await ctx.settle();
      expect(_queue(ctx), ['1', '3']);
      expect(find.text(t('taken_out', {'name': 'Song 2'})), findsOneWidget);
      await _tap(ctx, find.text(t('undo')));

      expect(_queue(ctx), ['1', '2', '3']);
      expect(_shown(tester), ['1', '2', '3']);
      expect(find.text(t('undo')), findsNothing);

      await ctx.fingers.pull(
        tester.getCenter(find.text('Song 3')),
        tester.getCenter(find.text('Song 3')) + const Offset(260, 0),
      );
      await ctx.settle(undoDuration + const Duration(seconds: 3));
      expect(_queue(ctx), ['1', '2']);
      expect(find.text(t('undo')), findsNothing);
      await ctx.finish();
    });

    testWidgets('keeps the song that plays, however it is pulled', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);
      final title = tester.getCenter(find.descendant(of: find.byType(QueuePanel), matching: find.text('Song 1')));

      await ctx.fingers.pull(title, title - const Offset(220, 0));
      await ctx.settle();

      expect(_queue(ctx), ['1', '2', '3']);
      await ctx.finish();
    });

    testWidgets('asks whoever else decides about it, and cannot promise to undo that', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);
      final leader = ctx.session.player.queue.director = _Leader();

      await ctx.fingers.pull(_gripOf(tester, 2), _gripOf(tester, 3));
      await ctx.settle();
      await ctx.fingers.pull(
        tester.getCenter(find.text('Song 2')),
        tester.getCenter(find.text('Song 2')) - const Offset(220, 0),
      );
      await ctx.settle();

      expect(leader.asked, ['move 2', 'remove']);
      expect(tester.getTopLeft(find.text('Song 2')).dx, tester.getTopLeft(find.text('Song 3')).dx);
      expect(find.text(t('undo')), findsNothing);
      ctx.session.player.queue.director = null;
      await ctx.finish();
    });

    testWidgets('is shuffled, repeated, saved and cleared at its foot', (tester) async {
      final ctx = await _listen(tester, songs: 5);
      await _openQueue(ctx);
      Finder tile(String key) =>
          find.descendant(of: find.byType(SheetPage), matching: find.widgetWithText(ButtonTile, t(key)));
      QueueState queue() => ctx.session.player.queue.state.value;

      await _tap(ctx, tile('shuffle'));
      expect(queue().order, PlaybackOrder.shuffle);
      await _tap(ctx, tile('repeat'));
      expect(queue().repeat, isNot(RepeatMode.repeatNone));
      expect(tile('save'), findsOneWidget);
      await _tap(ctx, tile('clear'));

      expect(_queue(ctx), ['1']);
      expect(tile('clear'), findsNothing);
      await ctx.finish();
    });

    testWidgets('goes with the last song, also from below another menu', (tester) async {
      for (final hasMenu in [false, true]) {
        final ctx = await _listen(tester, songs: 1);
        await _openQueue(ctx);
        if (hasMenu) {
          await ctx.fingers.hold(
            tester.getCenter(find.descendant(of: find.byType(QueuePanel), matching: find.text('Song 1'))),
          );
          await ctx.settle();
          expect(find.byType(SheetPage), findsNWidgets(2));
        }

        await ctx.session.player.stop();
        await ctx.settle();

        expect(find.byType(SheetPage), findsNothing);
        expect(find.byType(NowPlayingScreen), findsNothing);
        await ctx.finish();
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('goes from below a page that was opened from it, which stays with its menus', (tester) async {
      for (final hasMenu in [false, true]) {
        final ctx = await _listen(tester, songs: 1);
        await _openQueue(ctx);
        await ctx.fingers.hold(tester.getCenter(_row(1)));
        await ctx.settle();
        await _tap(ctx, find.text(t('go_to_album')));
        expect(find.byType(AlbumScreen), findsOneWidget);
        if (hasMenu) {
          await ctx.fingers.hold(tester.getCenter(find.byType(SongRow).first));
          await ctx.settle();
        }

        await ctx.session.player.stop();
        await ctx.settle();

        expect(find.byType(SheetPage), hasMenu ? findsOneWidget : findsNothing);
        if (hasMenu) {
          await ctx.back();
        }
        expect(find.byType(AlbumScreen), findsOneWidget);
        await ctx.back();
        expect(find.byType(AlbumScreen), findsNothing);
        expect(find.byType(QueuePanel), findsNothing);
        expect(find.byType(NowPlayingScreen), findsNothing);
        await ctx.finish();
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('leaves the page where its name is typed, and is saved after its last song', (tester) async {
      final ctx = await _listen(
        tester,
        answers: {
          'POST /Playlists': const {'Id': 'new'},
        },
      );
      await _openQueue(ctx);
      await _tap(ctx, find.widgetWithText(ButtonTile, t('save')));
      await tester.enterText(find.byType(EditableText), 'Evening');

      await ctx.session.player.stop();
      await ctx.settle();
      expect(find.byType(QueuePanel, skipOffstage: false), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await ctx.settle();

      expect(ctx.server.changes.where((change) => change.startsWith('POST /Playlists')), hasLength(1));
      expect(find.byType(EditableText), findsNothing);
      await ctx.finish();
    });

    testWidgets('leaves the video that was started from a page over it, and that page', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);
      await ctx.fingers.hold(tester.getCenter(_row(1)));
      await ctx.settle();
      await _tap(ctx, find.text(t('go_to_album')));
      await ctx.play(newFilm(1));
      expect(find.byType(PlayerScreen), findsOneWidget);

      await ctx.session.player.stop();
      await ctx.settle();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.byType(AlbumScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has its foot below its last song for keys as well, and its songs above that', (tester) async {
      final ctx = await _listen(tester);
      await _openQueue(ctx);
      QueueState queue() => ctx.session.player.queue.state.value;

      await ctx.press([down, down]);
      expect(focusedSong(tester), 'Song 3');
      await ctx.press([down]);
      expect(focusedSong(tester), isNull);
      await ctx.press([select]);
      expect(queue().isShuffled, isTrue);
      await ctx.press([select, up]);
      expect(queue().isShuffled, isFalse);

      expect(focusedSong(tester), 'Song 1');
      await ctx.finish();
    });

    testWidgets('has nothing below it for keys once only one file of a book is left', (tester) async {
      final ctx = await _listen(tester, songs: 2, extra: {'Type': 'AudioBook'});
      await _openQueue(ctx);
      await ctx.press([down, down, right]);

      await ctx.press([select]);
      expect(_queue(ctx), ['1']);
      expect(focusedSong(tester), 'Song 1');
      await ctx.press([down]);

      expect(focusedSong(tester), 'Song 1');
      await ctx.finish();
    });

    testWidgets('of hundreds of songs has only those in sight, and begins at the one that plays', (tester) async {
      final ctx = TestContext(tester, MusicServer(songs: 300).all());
      await ctx.start(phone: _phone, edges: _edges);
      await ctx.playSongs(300, start: 200);
      await _openQueue(ctx);

      expect(find.byType(SongRow).evaluate().length, lessThan(40));
      expect(_row(201).hitTestable(), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stands beside the cover on a tablet on its side, with grips as well', (tester) async {
      final ctx = await _listen(tester, phone: const Size(1180, 820), edges: EdgeInsets.zero);
      await _tap(ctx, _button('queue'));
      expect(find.byType(SheetPage), findsNothing);
      expect(tester.getRect(find.byType(QueuePanel)).left, greaterThan(tester.getRect(_cover).right));

      await ctx.fingers.pull(_gripOf(tester, 2), _gripOf(tester, 3));
      await ctx.settle();

      expect(_queue(ctx), ['1', '3', '2']);
      await ctx.finish();
    });
  });

  group('a book', () {
    testWidgets('goes back and on by seconds and by chapters, and says which one that is', (tester) async {
      final ctx = await _listen(tester, songs: 1, answers: {'GET /Items/s1': _newBook()});
      expect(find.byType(SkipSign), findsNWidgets(2));
      expect(find.byIcon(AppIcons.shuffle), findsNothing);
      expect(find.widgetWithText(ButtonTile, t('queue')), findsNothing);
      expect(find.text('Part 1'), findsOneWidget);

      await ctx.playUntil(const Duration(seconds: 70));
      expect(find.text('Part 2'), findsOneWidget);
      await _tap(ctx, _button('next'));
      await ctx.settle(const Duration(seconds: 1));
      expect(ctx.playing.log.last, 'seek 120');

      await _tap(ctx, _button('skip_back'));
      await ctx.settle(const Duration(seconds: 1));
      expect(ctx.playing.log.last, 'seek 110');
      await ctx.finish();
    });

    for (final (name, phone, place) in const [
      ('to the start of its chapter for a finger', Size(1180, 820), 120),
      ('to its start on a TV', null, 0),
    ]) {
      testWidgets('on a wide page goes back $name', (tester) async {
        final ctx = await _listen(tester, songs: 1, phone: phone, answers: {'GET /Items/s1': _newBook()});
        await ctx.playUntil(const Duration(seconds: 150));

        phone == null ? await ctx.press([left, select]) : await _tap(ctx, _button('previous'));
        await ctx.settle(const Duration(seconds: 1));

        expect(ctx.playing.log.last, 'seek $place');
        await ctx.finish();
      });
    }

    testWidgets('on a wide page goes on for a finger up to its last chapter', (tester) async {
      final ctx = await _listen(tester, songs: 1, phone: const Size(1180, 820), answers: {'GET /Items/s1': _newBook()});
      Matcher hasNext(bool isEnabled) => isSemantics(isEnabled: isEnabled);

      expect(tester.getSemantics(_button('next')), hasNext(true));
      await _tap(ctx, _button('next'));
      await _tap(ctx, _button('next'));
      expect(tester.getSemantics(_button('next')), hasNext(false));
      await ctx.settle(const Duration(seconds: 1));

      expect(ctx.playing.log.last, 'seek 120');
      await ctx.session.player.seekTo(const Duration(seconds: 10));
      await ctx.settle();
      expect(tester.getSemantics(_button('next')), hasNext(true));
      await ctx.finish();
    });

    testWidgets('of one part has no way to the parts beside it', (tester) async {
      for (final (phone, skips) in const [(_phone, 2), (Size(1180, 820), 0)]) {
        final ctx = await _listen(tester, songs: 1, phone: phone, answers: {'GET /Items/s1': _newBook(chapters: 0)});

        expect(find.bySemanticsLabel(t('pause')), findsWidgets);
        expect(find.bySemanticsLabel(t('previous')), findsNothing);
        expect(find.bySemanticsLabel(t('next')), findsNothing);
        expect(find.byType(SkipSign), findsNWidgets(skips));
        await ctx.finish();
        await tester.pumpWidget(const SizedBox());
      }
    });
  });
}
