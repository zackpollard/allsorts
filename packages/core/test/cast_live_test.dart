@Tags(['live'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import '../../cast/test/hex.dart';
import '../../cast/test/pretended_device.dart';
import '../../cast/test/pretended_jellyfin_page.dart';
import 'cast_context.dart' show den, minute, second;
import 'fakes.dart';
import 'live.dart';
import 'page_server.dart';

/// Can be read, and shows nothing.
const _proof = '12130a097369676e61747572651206646576696365';

/// Everything here is on this computer, the Chromecast too.
class _Ways implements Ways {
  @override
  String? findOwn({required String towards}) => '127.0.0.1';

  @override
  Future<List<String>> lookUp(String name) async => const ['127.0.0.1'];
}

/// Plays films of a real server on a pretended Chromecast, whose page tells the server what it plays.
void main() => withServer('cast-page', (find) {
  late PretendedDevice device;
  late MemoryStore store;
  late Casts sut;
  late List<BaseItemDto> films;

  Casts restart() {
    final LiveContext(:client, :user, :logger) = find();
    final account = Account(
      serverId: user.serverId!,
      serverName: 'Test',
      userId: user.id!,
      userName: user.name!,
      token: client.token,
    );
    final watch = Stopwatch()..start();
    return Casts(
      isOn: Observable(true),
      client: client,
      account: account,
      signIn: CastSignIn(client: client, account: account, store: store, logger: logger),
      address: CastAddress(ways: _Ways(), check: ServerConnector(client.transport, logger).check),
      store: store,
      open: (_) async => device.connect(),
      check: (_) => ProofFinding.genuine,
      findBitrate: () async => null,
      findPage: () => user.configuration?.castReceiverId,
      steady: () => watch.elapsed,
      logger: logger,
    );
  }

  Future<CastLink> cast([CastNeighbour neighbour = den]) async {
    final link = await sut.open(neighbour, mayTrust: () async => false);
    expect(link, isNotNull, reason: '${sut.news.value?.trouble}');
    return link!;
  }

  /// What the page says to the server, and the server to everyone who asks.
  Future<List<SessionInfoDto>> findPages([CastNeighbour neighbour = den]) async => [
    for (final session in await find().client.session.getSessions())
      if (session.client == 'Chromecast' && session.deviceName == neighbour.name && session.nowPlayingItem != null)
        session,
  ];

  Future<void> until(String what, FutureOr<bool> Function() isSo) async {
    final watch = Stopwatch()..start();
    while (!await isSo()) {
      // The server converts what it gives out, for which it may need long.
      watch.elapsed < minute ? await Future<void>.delayed(second ~/ 10) : fail('Never: $what');
    }
  }

  Future<UserItemDataDto> findState(BaseItemDto film) async =>
      (await find().client.library.getItem(itemId: film.id!)).userData!;

  Future<Duration> findPlace(BaseItemDto film) async => (await findState(film)).playbackPositionTicks!.ticks;

  /// After the test the server knows nothing of it.
  Future<void> keepState(BaseItemDto film) async {
    final UserItemDataDto(:playbackPositionTicks, :played) = await findState(film);
    addTearDown(
      () => find().client.userData.updateItemUserData(
        itemId: film.id!,
        body: UpdateUserItemDataDto.of(playbackPositionTicks: playbackPositionTicks, played: played),
      ),
    );
  }

  RemotePlayer control(CastLink link) {
    final watch = Stopwatch()..start();
    return RemotePlayer(
      link: link,
      library: find().library,
      session: link.session,
      steady: () => watch.elapsed,
      logger: find().logger,
      onStarted: () {},
      onProblem: (problem) => fail('$problem'),
    )..follow();
  }

  List<MediaStream> streams(BaseItemDto item, MediaStreamType type) => [
    for (final stream in item.mediaSources.firstOrNull?.mediaStreams ?? const <MediaStream>[])
      if (stream.type == type) stream,
  ];

  setUpAll(() async {
    final LiveContext(:client, :user) = find();
    final found = await client.library.getItems(
      userId: user.id,
      recursive: true,
      includeItemTypes: [BaseItemKind.movie],
      fields: [ItemFields.mediaSources, ItemFields.mediaStreams],
    );
    films = found.items..sort((a, b) => (b.runTimeTicks ?? 0).compareTo(a.runTimeTicks ?? 0));
  });

  setUp(() {
    store = MemoryStore();
    PretendedPage newPage() => PretendedJellyfinPage(
      open: ({required address, required token, required name}) =>
          PageServer(address: address, token: token, name: name, transport: find().client.transport),
    );
    final page = find().user.configuration?.castReceiverId ?? jellyfinCastPage;
    device = PretendedDevice(pages: {page: newPage})..proof = hex(_proof);
    sut = restart();
  });

  tearDown(() async {
    await sut.signOut();
    device.page?.end();
    expect(await findPages(), isEmpty);
    expect(store.values, isEmpty);
  });

  test('a film plays there as the server knows, also after the app was gone, and stops at its place', () async {
    final film = films.first;
    expect(film.runTimeTicks!.ticks, greaterThan(minute * 10), reason: 'Places in short films are not kept');
    await keepState(film);

    final first = control(await cast());
    expect(await first.play([film], start: 0, from: minute * 4), isTrue);
    await until('it moves', () => sut.news.value?.step == CastStep.ready);
    await until('the server hears of it', () async => (await findPages()).isNotEmpty);
    final [playing] = await findPages();
    expect((playing.nowPlayingItem!.id, playing.userName), (film.id, find().user.name));

    sut.leave();
    sut = restart();
    final link = await sut.rejoin();
    final second = control(link!);
    await until('it is known again', () => second.item?.name == film.name);
    expect(second.item!.id, film.id);
    expect(second.position, greaterThan(minute * 4));

    await second.seekTo(minute * 6);
    await until('it is there', () => (second.position - minute * 6).abs() < const Duration(seconds: 2));
    final token = store.values.entries.singleWhere((entry) => entry.key.endsWith('/cast')).value;
    await second.stop();
    await link.leave();

    expect(await findPlace(film), greaterThanOrEqualTo(minute * 6));
    expect(device.page, isNull);
    await expectLater(
      find().client.withToken(token).user.getCurrentUser(),
      throwsA(isA<RequestRejected>().having((error) => error.isUnauthorized, 'isUnauthorized', isTrue)),
    );
  });

  test('the next film plays on there each time that somebody leaves', () async {
    final [film, next, ...] = films;
    await keepState(film);
    await keepState(next);
    var remote = control(await cast());
    await remote.play([film, next], start: 0, from: film.runTimeTicks!.ticks - second * 5);
    await until('the page has begun the next one', () => remote.item?.id == next.id && remote.position > second);
    final page = device.page! as PretendedJellyfinPage;

    for (var times = 0; times < 2; times++) {
      sut.leave();
      await Future<void>.delayed(second * 2);
      expect((device.lines, page.itemId, page.state), (0, next.id, 'PLAYING'));
      expect((await findPages()).map((session) => session.nowPlayingItem!.id), [next.id]);

      sut = restart();
      remote = control((await sut.rejoin())!);
      await until('it is known again', () => remote.item?.name == next.name);
      expect(remote.queue.value.index, 1);
    }
  });

  test('another sound and other subtitles are the ones that somebody chose', () async {
    final film = films.firstWhere(
      (film) => streams(film, MediaStreamType.audio).length > 1 && streams(film, MediaStreamType.subtitle).isNotEmpty,
    );
    final sound = streams(film, MediaStreamType.audio).last.index!;
    final text = streams(film, MediaStreamType.subtitle).last.index!;
    final remote = control(await cast());
    await remote.play([film], start: 0);
    await until('it moves', () => sut.news.value?.step == CastStep.ready);
    PretendedStream? findStream() => switch (device.page) {
      final PretendedJellyfinPage page when page.isOn => page.stream,
      _ => null,
    };

    await remote.selectAudio(sound);
    await until('the page has the sound', () => findStream()?.audio == sound);
    await remote.selectSubtitle(text);
    await until('the page has the subtitles', () => findStream()?.subtitle == text);

    expect(findStream()!.audio, sound);
    await until('it says so', () => remote.tracks.subtitleIndex == text);
    expect(remote.tracks.audioIndex, sound);
    // The server takes two seconds to end what it converts for a page that stops, and answers only then.
    await Future<void>.delayed(second * 3);
    expect((device.page! as PretendedJellyfinPage).isCovered, isFalse);
  });

  // Of the second name the page leaves nothing.
  for (final name in [den.name, 'Σαλόνι']) {
    test('a stop that the page of $name writes in a way of its own reaches the server, and counts once', () async {
      final neighbour = (id: 'den', name: name, model: '', address: '127.0.0.1', port: 8009, hasPicture: true);
      final film = films.first;
      await keepState(film);
      final remote = control(await cast(neighbour));
      await remote.play([film], start: 0, from: minute * 5);
      await until('it moves', () => remote.position > minute * 5 + second * 2);
      final plays = (await findState(film)).playCount;
      (device.page! as PretendedJellyfinPage).isBroken = true;
      expect(await findPages(neighbour), hasLength(1));

      await remote.stop();
      await until('the server knows that it is over', () async => (await findPages(neighbour)).isEmpty);

      expect(await findPlace(film), greaterThan(minute * 5 + second * 2));
      expect((await findState(film)).playCount, plays);
    });
  }

  test('a film that is stopped while it loads keeps its place, also after another', () async {
    final [film, next, ...] = films;
    expect(next.runTimeTicks!.ticks, greaterThan(minute * 10), reason: 'Places in short films are not kept');
    await keepState(film);
    await keepState(next);
    final link = await cast();
    final remote = control(link);
    await remote.play([film], start: 0, from: minute * 4);
    await until('it moves', () => remote.position > minute * 4 + second);
    (device.page! as PretendedJellyfinPage).takes = (_) => minute;

    await remote.play([next], start: 0, from: minute * 5);
    await until(
      'the server has a wrong place',
      () async => (await findPages()).firstOrNull?.nowPlayingItem?.id == next.id,
    );
    await remote.stop();
    await until('the server knows that it is over', () async => (await findPages()).isEmpty);

    expect(await findPlace(next), minute * 5);
  });

  /// One that the server needs long for.
  BaseItemDto? findLong() => films
      .where((film) => streams(film, MediaStreamType.video).any((video) => video.videoRange == VideoRange.hdr))
      .firstOrNull;

  /// Without one that runs, the server keeps all but the speed of the last.
  Future<bool> isConverted() async => (await find().client.session.getSessions()).any(
    (session) => session.deviceName == den.name && session.transcodingInfo?.framerate != null,
  );

  test('a film that is stopped while it loads is not converted any more', () async {
    final film = findLong();
    if (film == null) {
      return markTestSkipped('No film here takes the server long');
    }

    await keepState(film);
    final remote = control(await cast());
    await remote.play([film], start: 0, from: minute);
    await until('the server converts it', isConverted);
    expect((device.page! as PretendedJellyfinPage).isLoading, isTrue);

    await remote.stop();
    await until('it ends', () async => !await isConverted());

    // The server would begin it anew for what the page has asked for.
    await Future<void>.delayed(second * 10);
    expect(await isConverted(), isFalse);
  });

  test('neither is one that the page went on to while the app was gone', () async {
    final next = findLong();
    if (next == null) {
      return markTestSkipped('No film here takes the server long');
    }

    final film = films.firstWhere((film) => film.id != next.id);
    await keepState(film);
    await keepState(next);
    await control(await cast()).play([film, next], start: 0, from: film.runTimeTicks!.ticks - second * 5);
    final page = device.page! as PretendedJellyfinPage;
    await until('it plays', () => page.state == 'PLAYING');
    sut.leave();
    await until('the page loads the next one', () => page.isLoading && page.itemId == next.id);
    await until('the server converts it', isConverted);

    sut = restart();
    final remote = control((await sut.rejoin())!);
    expect(remote.session.value.nowPlayingItem?.id, next.id);
    expect(page.isLoading, isTrue);
    await remote.stop();
    await until('it ends', () async => !await isConverted());

    await Future<void>.delayed(second * 10);
    expect(await isConverted(), isFalse);
    expect(device.page, isNull);
  });

  test('a film that did not come is in sight when it is chosen again', () async {
    final film = films.first;
    await keepState(film);
    final remote = control(await cast());
    final page = device.page! as PretendedJellyfinPage..takes = (_) => second * 3;
    await remote.play([film], start: 0, from: minute * 4);
    await until('it loads', () => page.isLoading);
    await page.press('Stop');
    await until('it is over', () => sut.news.value?.trouble == CastTrouble.gaveUp);

    await remote.play([film], start: 0, from: minute * 4);
    await until('it moves', () => remote.position > minute * 4 + second * 3);

    expect(page.isCovered, isFalse);
  });

  test('the end of the last film is one for the server as well', () async {
    final film = films.first;
    await keepState(film);
    final link = await cast();
    final remote = control(link);
    await remote.play([film], start: 0, from: film.runTimeTicks!.ticks - second * 5);
    await until('it is on', () async => (await findPages()).isNotEmpty);
    final plays = (await findState(film)).playCount;

    await until('it is over', () async => remote.item == null && (await findPages()).isEmpty);

    final UserItemDataDto(:played, :playCount) = await findState(film);
    expect((played, playCount), (true, plays));
  });
});
