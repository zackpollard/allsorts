import 'package:client/components/desk_text.dart';
import 'package:client/constants.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/search_view.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'music_server.dart';

const _window = Size(1280, 800);
const _space = LogicalKeyboardKey.space;
const _k = LogicalKeyboardKey.keyK;
const _j = LogicalKeyboardKey.keyJ;
const _l = LogicalKeyboardKey.keyL;
const _m = LogicalKeyboardKey.keyM;
const _f = LogicalKeyboardKey.keyF;
const _ctrl = LogicalKeyboardKey.controlLeft;

/// What Flutter makes of these two on Windows.
const _nextOnWindows = LogicalKeyboardKey(0xB0);
const _previousOnWindows = LogicalKeyboardKey(0xB1);

void main() {
  PlaybackPhase phaseOf(TestContext ctx) => ctx.session.player.playback.state.value.phase;

  List<String> logOf(TestContext ctx) => ctx.platform.player.sessions.last.log;

  /// On the page of a film, with a song playing behind it.
  Future<TestContext> startWithSong(WidgetTester tester) async {
    final ctx = TestContext(tester, songAnswers);
    await ctx.start(window: _window);
    await ctx.playSongs(1);
    await ctx.back();
    return ctx;
  }

  for (final (name, window) in [('at a desk', _window), ('at a TV with a keyboard', null)]) {
    testWidgets('a video is paused and moved with letters $name', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: window);
      await ctx.play(newFilm(1), from: const Duration(minutes: 10));

      await ctx.press([_space]);
      expect(phaseOf(ctx), PlaybackPhase.paused);
      await ctx.press([_k]);
      expect(phaseOf(ctx), PlaybackPhase.playing);
      await ctx.press([_l]);
      await ctx.settle(const Duration(seconds: 3));
      final ahead = int.parse(logOf(ctx).last.split(' ').last);
      expect(ahead, greaterThan(600));
      await ctx.press([_j, _j]);
      await ctx.settle(const Duration(seconds: 3));

      expect(int.parse(logOf(ctx).last.split(' ').last), lessThan(ahead));
      await ctx.finish();
    });
  }

  /// Goes the way of a key by hand, because a test can only pretend keys that Flutter has a name for.
  void send(LogicalKeyboardKey key, PhysicalKeyboardKey physicalKey, {String? character}) {
    final press = KeyDownEvent(
      logicalKey: key,
      physicalKey: physicalKey,
      character: character,
      timeStamp: Duration.zero,
    );
    final focus = FocusManager.instance.primaryFocus!;
    [focus, ...focus.ancestors].any((node) => node.onKeyEvent?.call(node, press) == KeyEventResult.handled);
  }

  for (final (name, previous, next) in [
    ('', previousKey, nextKey),
    (' of a keyboard on Windows', _previousOnWindows, _nextOnWindows),
  ]) {
    testWidgets('a film by itself goes to its start with the key for previous$name, and has nothing next', (
      tester,
    ) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);
      await ctx.play(newFilm(1), from: const Duration(minutes: 10));

      send(previous, PhysicalKeyboardKey.mediaTrackPrevious);
      await ctx.settle();
      expect(logOf(ctx).last, 'seek 0');
      send(next, PhysicalKeyboardKey.mediaTrackNext);
      await ctx.settle();

      expect(logOf(ctx).last, 'seek 0');
      expect(phaseOf(ctx), PlaybackPhase.playing);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('whoever types the character that Windows has another key for goes nowhere in a film', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1), from: const Duration(minutes: 10));

    send(_previousOnWindows, PhysicalKeyboardKey.equal, character: '±');
    await ctx.settle();

    expect(logOf(ctx), isNot(contains('seek 0')));
    await ctx.finish();
  });

  testWidgets('a menu over the video leaves Space to it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1));
    await ctx.press([LogicalKeyboardKey.tab, down, enterKey]);
    expect(ModalRoute.of(tester.element(find.byType(PlayerScreen)))!.isCurrent, isFalse);

    await ctx.press([_space]);

    expect(phaseOf(ctx), PlaybackPhase.paused);
    await ctx.finish();
  });

  testWidgets('letters are for the music, and never start what is highlighted', (tester) async {
    final ctx = await startWithSong(tester);
    await ctx.press([down]);

    await ctx.press([_space]);
    expect(phaseOf(ctx), PlaybackPhase.paused);
    expect(ctx.session.music.song.value?.id, 's1');
    await ctx.press([_k]);
    expect(phaseOf(ctx), PlaybackPhase.playing);
    await ctx.press([_l]);

    expect(logOf(ctx).last, startsWith('seek'));
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('M turns the sound off and on, and says so for a moment', (tester) async {
    final ctx = await startWithSong(tester);

    await ctx.press([_m]);
    expect(logOf(ctx).last, 'volume 0.00');
    expect(find.text('Sound is off'), findsOneWidget);
    await ctx.press([_m]);
    expect(logOf(ctx).last, 'volume 1.00');
    expect(find.text('Volume 100%'), findsOneWidget);
    expect(find.text('Sound is off'), findsNothing);
    await ctx.settle(const Duration(seconds: 2));

    expect(find.text('Volume 100%'), findsNothing);
    await ctx.finish();
  });

  testWidgets('without speakers this is said once, and again to whoever makes it louder', (tester) async {
    final output = Observable(true);
    final ctx = TestContext(tester, songAnswers)..platform.hasSoundOutput = output;
    await ctx.start(window: _window);
    await ctx.playSongs(1);
    final words = find.textContaining('No speakers or headphones found');
    expect(words, findsNothing);

    output.value = false;
    await ctx.settle();
    expect(words, findsOneWidget);
    await ctx.settle(noticeDuration);
    expect(words, findsNothing);
    await ctx.press([_m]);
    expect(words, findsOneWidget);
    output.value = true;
    await ctx.press([_m]);

    expect(words, findsNothing);
    expect(find.text('Volume 100%'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('with nothing on they do nothing', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);

    for (final key in [_space, _k, _j, _l, _m, LogicalKeyboardKey.numpadAdd, LogicalKeyboardKey.minus]) {
      expect(await tester.sendKeyEvent(key), isFalse, reason: '$key');
    }

    await ctx.settle();
    expect(ctx.platform.player.sessions, isEmpty);
    await ctx.finish();
  });

  testWidgets('someone typing gets all of the letters', (tester) async {
    final ctx = await startWithSong(tester);
    await ctx.chord(_ctrl, _f);
    await ctx.press([up, enterKey]);
    final field = DeskText.inUse!;

    await ctx.type('jk lmf=-');

    expect(field.textEditingValue.text, 'jk lmf=-');
    expect(phaseOf(ctx), PlaybackPhase.playing);
    final volume = ctx.session.player.playback.volume.value;
    expect((volume.isMuted, volume.level), (false, PlaybackVolume.highest));
    expect(ctx.platform.fullScreen!.isOn.value, isFalse);
    await ctx.finish();
  });

  group('Ctrl and F', () {
    testWidgets('opens the search from any page', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);
      await ctx.press([down, enterKey]);
      expect(find.byType(DetailsScreen), findsOneWidget);

      await ctx.chord(_ctrl, _f);

      expect(find.byType(DetailsScreen), findsNothing);
      expect(find.byType(SearchView), findsOneWidget);
      expect(ctx.platform.fullScreen!.isOn.value, isFalse);
      await ctx.finish();
    });

    testWidgets('leaves a video alone', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);
      await ctx.play(newFilm(1));

      await ctx.chord(_ctrl, _f);

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.byType(SearchView, skipOffstage: false), findsNothing);
      await ctx.finish();
    });

    testWidgets('does nothing while nobody is signed in', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(isSignedIn: false, window: _window);

      await ctx.chord(_ctrl, _f);
      await ctx.press([_m]);

      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });
}
