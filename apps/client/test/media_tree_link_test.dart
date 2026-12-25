import 'dart:async';

import 'package:client/platform/platform.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

final _last = Account(serverId: 's1', serverName: 'Home', userId: 'u1', userName: 'Zed', token: 't1');
final _other = Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Ann', token: 't2');
const _cover = Artwork(itemId: 'al1', type: ImageType.primary, tag: 'cover');

/// Ann has a PIN and never used this phone. The other one, who did, was removed.
Future<void> _leaveAlone(KeyValueStore kept) async {
  final accounts = AccountStore(kept);
  for (final person in [_other, _last]) {
    await accounts.signIn(person, address: Uri.parse('http://server'));
  }
  await accounts.update(_other, (known) => known.copyWith(pin: () => '1234'));
  await accounts.remove(_last);
}

/// A phone where nobody has opened the app, with a car that asks it. Something may have happened there [before].
Future<TestContext> _begin(
  WidgetTester tester, {
  bool isSignedIn = true,
  Future<void> Function(KeyValueStore kept)? before,
}) async {
  final ctx = TestContext(tester, MusicServer(songs: 3).all());
  await before?.call(ctx.platform.store);
  ctx.server.answers['GET /Items/al1'] = newAlbum(1);
  ctx.platform.hasWindow = Observable(false);
  await ctx.begin(isSignedIn: isSignedIn, phone: const Size(390, 844));
  await ctx.settle();
  return ctx;
}

extension on TestContext {
  FakeTreeHost get car => platform.mediaTree!;

  PlaybackPhase get phase => session.player.playback.state.value.phase;

  List<String?> get queue => [for (final entry in session.player.queue.state.value.entries) entry.item.name];

  /// What a car gets to its question, or why it gets nothing.
  Future<Object?> ask(Future<Object?> Function(MediaTreeAnswers answers) question) async {
    Object? answer;
    unawaited(
      question(car.answers).then<void>(
        (it) => answer = it,
        onError: (Object error) {
          answer = (error as MediaException).problem;
        },
      ),
    );
    await settle();
    return answer;
  }

  Future<List<String>> list(String? id) async => [
    for (final entry in (await ask((car) => car.open(id)))! as List<MediaEntry>) entry.id,
  ];

  Future<Object?> tapInCar(String id) => ask((car) => car.play(id));

  Future<Object?> wish(MediaWish wish) => ask((car) => car.playWish(wish));
}

void main() {
  testWidgets('a car gets the places, what is in them and what somebody looks for', (tester) async {
    final ctx = await _begin(tester);

    expect(await ctx.list(null), ['home', 'library', 'books', 'watch']);
    expect(await ctx.list('albums'), contains('play/album/al1'));
    final found = (await ctx.ask((car) => car.search('song 1')))! as List<MediaEntry>;
    expect(found.map((entry) => entry.title), contains('Song 1'));
    await ctx.finish();
  });

  testWidgets('an album plays without a page, also while the app asks who is there', (tester) async {
    final ctx = await _begin(tester);
    final accounts = ctx.services.accounts;
    await accounts.update(ctx.session.account, (known) => known.copyWith(pin: () => '1234', isPinAlwaysAsked: true));
    accounts.leave(Absence.outOfSight);
    await ctx.settle(lockedReturnLimit);
    expect(accounts.comeBack(Absence.outOfSight), isTrue);
    expect(accounts.question.value, WatcherQuestion.pin);

    expect(await ctx.tapInCar('play/album/al1'), isNull);

    expect(ctx.phase, PlaybackPhase.playing);
    expect(ctx.queue, ['Song 1', 'Song 2', 'Song 3']);
    await ctx.finish();
  });

  testWidgets('a film is only listened to, without a page and with one', (tester) async {
    final ctx = await _begin(tester);
    final film = newFilm(
      1,
      extra: {
        'MediaSources': [
          {
            'Id': 'source1',
            'Protocol': 'File',
            'Container': 'mkv',
            'MediaStreams': [
              {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
              {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Channels': 2},
            ],
          },
        ],
      },
    );
    ctx.server.answers.addAll({
      'GET /Items': newPage([film]),
      'GET /Items/m1': film,
    });

    expect(await ctx.tapInCar('play/film/m1'), isNull);

    expect(ctx.queue, ['Film 1']);
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    ctx.platform.hasWindow!.value = true;
    await ctx.settle();
    expect(ctx.phase, PlaybackPhase.playing);
    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('somebody who was never here has to enter their PIN before a car hears of them', (tester) async {
    final ctx = await _begin(tester, isSignedIn: false, before: _leaveAlone);
    final accounts = ctx.services.accounts;
    expect((accounts.active.value?.userName, accounts.question.value), ('Ann', WatcherQuestion.pin));

    expect(await ctx.ask((car) => car.open('home')), MediaProblem.signedOut);
    expect(await ctx.tapInCar('play/album/al1'), MediaProblem.signedOut);
    expect(await ctx.wish(const MediaWish()), MediaProblem.signedOut);
    expect(ctx.server.requests, isEmpty);
    await accounts.activate(accounts.active.value);
    await ctx.settle();

    expect(ctx.car.renewed, [null]);
    expect(await ctx.tapInCar('play/album/al1'), isNull);
    expect(ctx.phase, PlaybackPhase.playing);
    await ctx.finish();
  });

  testWidgets('what a voice says plays, and nothing else does where there is no such thing', (tester) async {
    final ctx = await _begin(tester);
    final answers = ctx.server.answers;
    final all = {...answers};
    for (final names in ['GET /Items', 'GET /Artists', 'GET /Artists/AlbumArtists']) {
      answers[names] = newPage(const []);
    }
    expect(await ctx.wish(const MediaWish(words: 'song 2')), MediaProblem.nothingFound);
    expect(ctx.session.player.isIdle, isTrue);

    answers.addAll(all);
    expect(await ctx.wish(const MediaWish(words: 'song 2')), isNull);
    expect(ctx.queue.first, 'Song 2');
    await ctx.finish();
  });

  testWidgets('"play" alone goes on with what is only paused', (tester) async {
    final ctx = await _begin(tester);
    await ctx.tapInCar('play/album/al1');
    unawaited(ctx.session.entrance.press(const ControlPress(ControlButton.pause)));
    await ctx.settle();
    expect(ctx.phase, PlaybackPhase.paused);

    expect(await ctx.wish(const MediaWish()), isNull);

    expect(ctx.phase, PlaybackPhase.playing);
    expect(ctx.platform.player.sessions, hasLength(1));
    await ctx.finish();
  });

  testWidgets('what was heard last goes on after a restart', (tester) async {
    final ctx = await _begin(tester);
    await ctx.tapInCar('play/album/al1');
    await ctx.settle();
    ctx.session.player.stop();
    await ctx.settle();

    expect(await ctx.tapInCar(MediaTree.goOn), isNull);

    expect((ctx.phase, ctx.queue.length), (PlaybackPhase.playing, 3));
    await ctx.finish();
  });

  testWidgets('nobody is signed in, so everything but the places says so, and nobody asks a server', (tester) async {
    final ctx = await _begin(tester, isSignedIn: false);

    for (final question in <Future<Object?> Function(MediaTreeAnswers)>[
      (car) => car.open(null),
      (car) => car.open('home'),
      (car) => car.search('song'),
      (car) => car.play('play/album/al1'),
      (car) => car.playWish(const MediaWish(words: 'song')),
      (car) => car.playWish(const MediaWish()),
    ]) {
      expect(await ctx.ask(question), MediaProblem.signedOut);
    }

    expect(await ctx.ask((car) => car.loadPicture(_cover)), isNull);
    expect(ctx.server.requests, isEmpty);
    await ctx.finish();
  });

  testWidgets('a server that is away is said, for lists and for music', (tester) async {
    final ctx = await _begin(tester);
    ctx.server.answers['GET /Items'] = const ServerUnreachable('');

    expect(await ctx.ask((car) => car.open('albums')), MediaProblem.serverAway);
    expect(await ctx.tapInCar('play/album/al1'), MediaProblem.serverAway);
    await ctx.finish();
  });

  testWidgets('all is asked for again once somebody else is here, and only one place when it changed', (tester) async {
    final ctx = await _begin(tester);
    expect(ctx.car.renewed, isEmpty, reason: 'nobody has asked for anything yet');

    await ctx.tapInCar('play/album/al1');
    expect(ctx.car.renewed, ['home']);

    await ctx.services.accounts.signIn(_other, address: Uri.parse('http://server'));
    await ctx.settle();
    expect(ctx.car.renewed, ['home', null]);
    await ctx.tapInCar('play/album/al1');
    expect(ctx.car.renewed, ['home', null, 'home']);

    await ctx.services.signOut(_other);
    await ctx.settle();
    expect(ctx.car.renewed.last, isNull);
    await ctx.finish();
  });

  testWidgets('a picture comes from the server of whoever is here, and none is no trouble', (tester) async {
    final ctx = await _begin(tester);
    final pictures = ctx.servePictures();

    expect(await ctx.ask((car) => car.loadPicture(_cover)), isNotEmpty);

    pictures.isDown = true;
    expect(
      await ctx.ask((car) => car.loadPicture(const Artwork(itemId: 'al2', type: ImageType.primary, tag: 'x'))),
      isNull,
    );
    await ctx.finish();
  });
}
