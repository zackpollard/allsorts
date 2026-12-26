@Tags(['live'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:core/src/downloads/mp4/mp4_boxes.dart';
import 'package:core/src/downloads/mp4/mp4_fragment.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fakes.dart';
import 'io_downloads.dart';
import 'live.dart';
import 'phones.dart';
import 'playback_test.dart' show FakePlayer;

/// Carries questions to the server for as long as it is not away.
class _Line implements ApiTransport {
  _Line(this._transport);

  final ApiTransport _transport;
  bool isAway = false;

  @override
  Future<ApiResponse> send(ApiRequest request) =>
      isAway ? Future.error(const ServerUnreachable('away', wasHeard: false)) : _transport.send(request);
}

/// How many pictures or pieces of sound are in each track of an MP4, and when that is over.
Future<List<({int count, double seconds})>> _readTracks(File file) async {
  final own = await file.open();
  try {
    // The index stands behind everything else.
    for (var at = 0; ;) {
      await own.setPosition(at);
      final head = ByteData.sublistView(await own.read(16));
      final size = head.getUint32(0) == 1 ? head.getUint64(8) : head.getUint32(0);
      if (String.fromCharCodes(Uint8List.sublistView(head, 4, 8)) == 'moov') {
        await own.setPosition(at);
        final index = readBoxes(await own.read(size)).single;
        final perSecond = readTimescale(index.find(['mvhd']));
        return [
          for (final track in index.findAll(['trak'])) _readTrack(track, perSecond),
        ];
      }

      at += size;
    }
  } finally {
    await own.close();
  }
}

({int count, double seconds}) _readTrack(Mp4Box trak, int perSecond) {
  final sizes = BoxReader(trak.find(['mdia', 'minf', 'stbl', 'stsz']))..skip(4);
  // When it was made and changed, its number, and an empty field.
  final head = BoxReader(trak.find(['tkhd']))..skip(16);
  return (count: sizes.next(), seconds: head.nextTime() / perSecond);
}

/// Takes titles along from a real server, watches them, and tells it later. What it marked there is put back.
///
/// Copies are made of the three shortest films that a phone does not play. `TITLES` names others: films, seasons, and
/// songs, with `|` in between. `COPIES` is a folder where they stay, for whoever wants to look into them.
void main() => withServer('downloads', (find) {
  const player = PlaybackCapabilities(
    containers: ['mkv', 'mp4'],
    video: [
      VideoSupport(codec: 'h264', maxBitDepth: 10),
      VideoSupport(codec: 'hevc', maxBitDepth: 10),
    ],
    audioContainers: ['mp3', 'flac', 'm4a', 'ogg'],
    audioCodecs: ['aac', 'ac3', 'eac3', 'mp3', 'flac', 'opus', 'vorbis'],
    segmentFormat: SegmentFormat.ts,
    segmentVideoCodecs: ['h264'],
    segmentAudioCodecs: ['aac'],
  );
  late Directory root;
  late IoSource source;
  late FolderLease lease;
  late _Line line;
  late MemoryStore store;
  late AccountStore accounts;
  late Downloads downloads;
  late Account account;
  late PlaybackCapabilities capabilities;

  JellyfinClient newClient(ServerRoute route, {String? token}) =>
      JellyfinClient(route: route, identity: find().client.identity, transport: line, token: token);

  Downloads newDownloads() {
    source = IoSource();
    lease = FolderLease(IoFolder(root));
    return Downloads(
      accounts: accounts,
      newClient: newClient,
      folder: lease,
      fetcher: PlainFetcher(folder: lease, source: source, logger: find().logger, now: DateTime.now),
      files: IoReader(source),
      store: store,
      findCapabilities: () => capabilities,
      device: DevicePreferences(MemoryStore()),
      logger: find().logger,
      now: DateTime.now,
    );
  }

  /// As when the device ends it: nothing that is on its way gets anywhere.
  void endApp() {
    lease.isOver = true;
    source.close();
  }

  setUp(() async {
    final LiveContext(:client, :user) = find();
    capabilities = player;
    root = await Directory('.dart_tool/live-downloads').create(recursive: true);
    await for (final left in root.list()) {
      await left.delete(recursive: true);
    }
    line = _Line(client.transport);
    store = MemoryStore();
    accounts = AccountStore(store);
    account = Account(
      serverId: user.serverId!,
      serverName: 'Home',
      userId: user.id!,
      userName: 'Someone',
      token: client.token,
    );
    await accounts.signIn(account, address: client.baseUrl);
    downloads = newDownloads();
    await downloads.open();
  });
  tearDown(() async {
    endApp();
    await root.delete(recursive: true);
  });

  Future<List<BaseItemDto>> list(BaseItemKind kind, {String? parentId}) async => (await find().client.library.getItems(
    recursive: true,
    includeItemTypes: [kind],
    parentId: parentId,
    limit: 50,
  )).items;

  /// The longest film that comes as the file it is, or the shortest. Copies have tests of their own.
  Future<BaseItemDto?> findWhole({bool isLongest = true}) async {
    final films = await list(BaseItemKind.movie);
    films.sort((a, b) => a.runTimeTicks!.compareTo(b.runTimeTicks!));
    for (final film in isLongest ? films.reversed : films) {
      final offer = await downloads.of(account).look(film, DownloadKind.title);
      if (offer.copyCount == 0 && offer.unplayableCount == 0) {
        return film;
      }
    }
    return null;
  }

  Future<void> untilHere(DownloadWish Function() find, {FetchPhase phase = FetchPhase.done}) async {
    for (var tries = 0; downloads.of(account).sumUp(find()).phase != phase; tries++) {
      expect(tries, lessThan(1200), reason: '${downloads.of(account).sumUp(find())}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Waits until the server is away, see [IoSource.cutAfter], or until everything came before that.
  Future<void> untilCut() async {
    final person = downloads.of(account);
    final watch = Stopwatch()..start();
    while (source.cutAfter != 0 && person.sumUp(person.wishes.single).phase != FetchPhase.done) {
      expect(watch.elapsed, lessThan(const Duration(minutes: 5)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// The device ends the app, and someone opens it again.
  Future<void> restart() async {
    endApp();
    // What is being written at that moment is written.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    downloads = newDownloads();
    await downloads.open();
  }

  /// What was on its way goes as soon as it has stopped.
  Future<void> untilEmpty() async {
    for (var tries = 0; root.listSync().isNotEmpty; tries++) {
      expect(tries, lessThan(200), reason: '${root.listSync()}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Runs [body], and leaves the server knowing of [ids] what it did before.
  Future<void> keepingMarks(Iterable<String> ids, Future<void> Function() body) async {
    final LiveContext(:client) = find();
    final before = {for (final id in ids) id: await client.userData.getItemUserData(itemId: id)};
    try {
      await body();
    } finally {
      for (final MapEntry(key: id, value: marks) in before.entries) {
        await client.userData.markUnplayedItem(itemId: id);
        await client.userData.updateItemUserData(
          itemId: id,
          body: UpdateUserItemDataDto.of(
            playbackPositionTicks: marks.playbackPositionTicks ?? 0,
            playCount: marks.playCount ?? 0,
            played: marks.played ?? false,
            isFavorite: marks.isFavorite ?? false,
            lastPlayedDate: marks.lastPlayedDate,
          ),
        );
      }
    }
  }

  QueuePlayer newPlayer(HereClient client, PersonDownloads here, FakePlayer device) {
    final LiveContext(:logger) = find();
    final queue = PlayQueue();
    final preferences = DevicePreferences(MemoryStore());
    return QueuePlayer(
      queue: queue,
      library: Library(client: client, logger: logger),
      extras: VideoExtras(client: client, logger: logger),
      profile: Profile(client: client, logger: logger),
      connection: Connection(client: client, device: preferences, logger: logger),
      device: preferences,
      person: PersonPreferences(MemoryStore(), 'p'),
      logger: logger,
      playback: Playback(
        client: client,
        player: device,
        planner: PlaybackPlanner(client: client, findCapabilities: () => capabilities, here: here),
        reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
        files: HereFiles(files: FakeFiles(const {}), here: here, downloads: downloads),
        logger: logger,
      ),
    );
  }

  test('a film comes in two goes, plays from its file without the server, and is told of later', () async {
    final film = await findWhole();
    if (film == null) {
      return markTestSkipped('No films on this server that play as they are');
    }

    final LiveContext(:client) = find();
    final isLong = film.runTimeTicks!.ticks >= shortestWithPlace;
    final offer = await downloads.of(account).look(film, DownloadKind.title);
    final file = offer.titles.single.files.single.source;
    expect(offer.isAllowed, isTrue);
    expect(offer.size, file.size);
    expect(offer.titles.single.files.single.canPlay, isTrue);

    final half = file.size! ~/ 2;
    source.cutAfter = half;
    await downloads.of(account).add(offer);
    await untilCut();
    await restart();
    await untilHere(() => downloads.of(account).wishes.single);
    final start = int.parse(source.starts.singleWhere((entry) => entry.endsWith('/Download')).split(' ').first);
    expect(start, inInclusiveRange(half - fetchBlockBytes, half + fetchBlockBytes));

    final here = downloads.of(account).findFile(film.id!)!;
    final kept = File.fromUri(here.uri);
    expect(await kept.length(), file.size);
    final whole = await HttpClient().getUrl(client.library.getDownloadUri(itemId: film.id!)).then((request) {
      request.headers.set(HttpHeaders.authorizationHeader, client.authorization);
      return request.close();
    });
    final own = await kept.open();
    await for (final block in whole) {
      expect(await own.read(block.length), block);
    }
    await own.close();

    await keepingMarks([film.id!], () async {
      final sut = HereClient(
        client: newClient(accounts.addressesOf(account.serverId)!, token: account.token),
        here: downloads.of(account),
        downloads: downloads,
        logger: find().logger,
        now: DateTime.now,
      );
      line.isAway = true;
      expect(await sut.look(), isFalse);
      final device = FakePlayer();
      final player = newPlayer(sut, downloads.of(account), device);
      await player.playAll([film]);
      expect(device.current.uri, here.uri);
      final middle = film.runTimeTicks!.ticks ~/ 2;
      device.current.position = middle;
      await player.tick();
      await player.stop();
      await player.playback.reported;
      final at = DateTime.now();

      line.isAway = false;
      await downloads.refresh();
      final told = await client.userData.getItemUserData(itemId: film.id!);
      // The server keeps no places in short ones.
      expect((told.playbackPositionTicks, told.played), (isLong ? middle.inTicks : 0, !isLong));
      expect(told.lastPlayedDate!.difference(at).abs(), lessThan(const Duration(seconds: 5)));

      // Somebody watches on elsewhere, and that is known here.
      await client.userData.updateItemUserData(
        itemId: film.id!,
        body: UpdateUserItemDataDto.of(playbackPositionTicks: middle.inTicks + 1000, lastPlayedDate: DateTime.now()),
      );
      await downloads.refresh();
      expect(downloads.of(account).find(film.id!)?.userData?.playbackPositionTicks, middle.inTicks + 1000);
    });
    await downloads.of(account).removeAll();
    await untilEmpty();
  });

  test('a watched film that is only looked at stays watched once the server is told', () async {
    final film = await findWhole();
    if (film == null) {
      return markTestSkipped('No films on this server that play as they are');
    }

    final LiveContext(:client) = find();
    final person = downloads.of(account);
    await person.add(await person.look(film, DownloadKind.title));
    await untilHere(() => person.wishes.single);
    final sut = HereClient(
      client: newClient(accounts.addressesOf(account.serverId)!, token: account.token),
      here: person,
      downloads: downloads,
      logger: find().logger,
      now: DateTime.now,
    );

    await keepingMarks([film.id!], () async {
      final watchedAt = DateTime.utc(2026);
      await client.userData.updateItemUserData(
        itemId: film.id!,
        body: UpdateUserItemDataDto.of(played: true, playCount: 1, playbackPositionTicks: 0, lastPlayedDate: watchedAt),
      );
      await downloads.refresh();
      line.isAway = true;
      await sut.look();
      await sut.session.reportPlaybackStart(body: PlaybackStartInfo.of(itemId: film.id!));
      await sut.session.reportPlaybackStopped(
        body: PlaybackStopInfo.of(itemId: film.id!, positionTicks: film.runTimeTicks! ~/ 100),
      );
      expect(person.find(film.id!)?.isPlayed, isTrue);

      line.isAway = false;
      await downloads.refresh();
      final told = await client.userData.getItemUserData(itemId: film.id!);
      expect((told.played, told.playbackPositionTicks, told.lastPlayedDate), (true, 0, watchedAt));
    });
  });

  test('a film goes with its library', () async {
    final film = await findWhole(isLongest: false);
    final LiveContext(:client, :user) = find();
    if (film == null || user.policy?.isAdministrator != true) {
      return markTestSkipped('No films on this server that play as they are, or nobody who can add people');
    }

    const name = 'core-live-downloads';
    final guest = await client.user.createUserByName(
      body: CreateUserByName.of(name: name, password: name),
    );
    try {
      final signedIn = await client.authentication.authenticateUserByName(
        body: AuthenticateUserByName.of(username: name, pw: name),
      );
      final account = Account(
        serverId: user.serverId!,
        serverName: 'Home',
        userId: guest.id!,
        userName: name,
        token: signedIn.accessToken,
      );
      await accounts.signIn(account, address: client.baseUrl);
      final person = downloads.of(account);
      await person.add(await person.look(film, DownloadKind.title));
      for (var tries = 0; person.titles.isEmpty; tries++) {
        expect(tries, lessThan(1200));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await person.refresh();
      expect(person.titles, hasLength(1));

      await client.user.updateUserPolicy(
        userId: guest.id!,
        body: UserPolicy({...guest.policy!.json, 'EnableAllFolders': false, 'EnabledFolders': const <String>[]}),
      );
      await person.refresh();
      expect(person.wishes, isEmpty);
      await untilEmpty();
    } finally {
      await client.user.deleteUser(userId: guest.id!);
    }
  });

  test('a season comes with what its pages need, and marks of it are told later', () async {
    final seasons = await list(BaseItemKind.season);
    if (seasons.isEmpty) {
      return markTestSkipped('No series on this server');
    }

    final LiveContext(:client) = find();
    final season = seasons.first;
    await downloads.of(account).add(await downloads.of(account).look(season, DownloadKind.whole));
    await untilHere(() => downloads.of(account).wishes.single);
    final person = downloads.of(account);
    final episodes = person.titles;
    expect(episodes, isNotEmpty);

    await keepingMarks([for (final episode in episodes) episode.id!], () async {
      final sut = HereClient(
        client: newClient(accounts.addressesOf(account.serverId)!, token: account.token),
        here: person,
        downloads: downloads,
        logger: find().logger,
        now: DateTime.now,
      );
      line.isAway = true;
      await sut.look();
      final library = Library(client: sut, logger: find().logger);
      expect([for (final item in await library.getSeasons(season.seriesId!)) item.id], [season.id]);
      final listed = await library.getEpisodes(seriesId: season.seriesId!, seasonId: season.id!);
      expect([for (final item in listed) item.id], [for (final item in episodes) item.id]);
      await library.setPlayed(listed.first.id!, isPlayed: true);
      await library.setFavorite(listed.last.id!, isFavorite: true);

      line.isAway = false;
      await downloads.refresh();
      expect((await client.userData.getItemUserData(itemId: listed.first.id!)).played, isTrue);
      expect((await client.userData.getItemUserData(itemId: listed.last.id!)).isFavorite, isTrue);
    });
  });

  test('an album comes as a whole, and its songs play from here', () async {
    final albums = await list(BaseItemKind.musicAlbum);
    if (albums.isEmpty) {
      return markTestSkipped('No music on this server');
    }

    final album = albums.first;
    final offer = await downloads.of(account).look(album, DownloadKind.whole);
    await downloads.of(account).add(offer);
    await untilHere(() => downloads.of(account).wishes.single);
    final person = downloads.of(account);
    final songs = await person.getSongs(album.id!);
    expect(songs, hasLength(offer.titles.length));
    expect((await person.getTitles()).single.id, album.id);

    await keepingMarks([for (final song in songs) song.id!], () async {
      final sut = HereClient(
        client: newClient(accounts.addressesOf(account.serverId)!, token: account.token),
        here: person,
        downloads: downloads,
        logger: find().logger,
        now: DateTime.now,
      );
      line.isAway = true;
      await sut.look();
      final device = FakePlayer();
      final player = newPlayer(sut, person, device);
      await player.playAll(songs);
      expect(device.current.uri.isScheme('file'), isTrue);
      await player.stop();
      await player.playback.reported;

      line.isAway = false;
      await downloads.refresh();
      final told = await find().client.userData.getItemUserData(itemId: songs.first.id!);
      expect(told.played, isTrue);
      expect(told.lastPlayedDate!.difference(DateTime.now()).abs(), lessThan(const Duration(seconds: 10)));
    });
  });

  Future<List<BaseItemDto>> listCopied(PersonDownloads person) async {
    if (Platform.environment['TITLES'] case final String names) {
      final found = await find().client.library.getItems(
        recursive: true,
        includeItemTypes: [BaseItemKind.movie, BaseItemKind.video, BaseItemKind.season, BaseItemKind.audio],
      );
      return [...found.items.where((item) => names.split('|').any(item.name!.startsWith))];
    }

    final films = await list(BaseItemKind.movie);
    final copied = <BaseItemDto>[];
    for (final film in films..sort((a, b) => a.runTimeTicks!.compareTo(b.runTimeTicks!))) {
      if (copied.length < 3 && (await person.look(film, DownloadKind.title)).copyCount == 1) {
        copied.add(film);
      }
    }
    return copied;
  }

  final allCodecs = PlaybackCapabilities(
    containers: iphone.containers,
    video: const [
      VideoSupport(codec: 'h264'),
      VideoSupport(codec: 'hevc', maxBitDepth: 10),
      VideoSupport(codec: 'av1', maxBitDepth: 10),
    ],
    audioCodecs: iphone.audioCodecs,
    segmentFormat: iphone.segmentFormat,
    segmentVideoCodecs: iphone.segmentVideoCodecs,
    segmentAudioCodecs: iphone.segmentAudioCodecs,
  );

  Future<BaseItemDto> findShortest() async =>
      (await list(BaseItemKind.movie)).reduce((a, b) => a.runTimeTicks! < b.runTimeTicks! ? a : b);

  test('a film says what came where the owner switches its codec off before its turn', () async {
    capabilities = allCodecs;
    const quality = Quality.custom(CustomQuality(codec: 'hevc', lines: 360, most: 1000000));
    final film = await findShortest();
    final person = downloads.of(account);
    late TitleCopy copy;
    final isChanged = await find().withSwitches({'AllowHevcEncoding': true}, () async {
      final offer = await person.look(film, DownloadKind.title, quality: quality);
      await find().withSwitches({'AllowHevcEncoding': false}, () async {
        await person.add(offer);
        await untilHere(() => person.wishes.single);
        await downloads.settle();
        copy = TitleCopy.of(person.findFile(film.id!)!.source)!;
      });
    });
    if (!isChanged) {
      return markTestSkipped('This person does not run the server');
    }

    expect((copy.promised?.codec, copy.made?.codec, copy.isAsPromised), ('hevc', 'h264', false));
  });

  for (final codec in ['h264', 'hevc', 'av1']) {
    test('a film comes in $codec where somebody chose that, in two goes, and as the server said', () async {
      capabilities = allCodecs;
      final film = await findShortest();
      final quality = Quality.custom(CustomQuality(codec: codec, lines: 720, most: 3000000));
      final person = downloads.of(account);
      final offer = await person.look(film, DownloadKind.title, quality: quality);
      final forecast = offer.titles.single.files.single.forecast!;
      expect(forecast.delivery, Delivery.converted);
      if (forecast.gaps.contains(QualityGap.codecSwitchedOff)) {
        return markTestSkipped('The owner of this server has switched $codec off');
      }

      source.cutAfter = offer.size ~/ 3;
      await person.add(offer);
      await untilCut();
      await restart();
      await untilHere(() => downloads.of(account).wishes.single);
      // What came is written down right after it is here.
      await downloads.settle();
      final (source: file, :uri) = downloads.of(account).findFile(film.id!)!;
      final copy = TitleCopy.of(file)!;
      final kept = File.fromUri(uri);
      printOnFailure('promised ${copy.promised}, made ${copy.made}, guess ${copy.size}, ${await kept.length()} bytes');
      if (Platform.environment['COPIES'] case final String folder) {
        await kept.copy('$folder/$codec.mp4');
        await File(
          '$folder/$codec.txt',
        ).writeAsString('${copy.promised}\n${copy.made}\n${copy.size} ${await kept.length()}\n');
      }
      expect((copy.made?.codec, copy.isAsPromised), (codec, true));
      final tracks = await _readTracks(kept);
      final seconds = film.runTimeTicks!.ticks.inMilliseconds / Duration.millisecondsPerSecond;
      expect([for (final track in tracks) track.seconds], everyElement(closeTo(seconds, 1)));
      expect(find().logger.errors, isEmpty);
    });
  }

  test('an album comes with no more bits than somebody allows', () async {
    final album = (await list(BaseItemKind.musicAlbum)).firstOrNull;
    if (album == null) {
      return markTestSkipped('This server has no music');
    }

    capabilities = iphone;
    const quality = Quality.upTo(128000);
    final person = downloads.of(account);
    final offer = await person.look(album, DownloadKind.whole, quality: quality);
    expect(offer.gaps, isEmpty);
    await person.add(offer);
    await untilHere(() => person.wishes.single);
    await downloads.settle();
    for (final title in person.wishes.single.titles) {
      final TitleCopy(:made, :promised, :size, :isAsPromised) = TitleCopy.of(title.mediaSources.single)!;
      printOnFailure(
        '${title.name}: promised $promised, made $made, guess $size, ${person.reportOf(title).received} bytes',
      );
      if (Platform.environment['COPIES'] case final String folder) {
        await File('$folder/songs.txt').writeAsString(
          '${TitleCopy.of(title.mediaSources.single)!.recipe}\n$promised\n$made\n$size ${person.reportOf(title).received}\n',
          mode: FileMode.append,
        );
      }
      expect((made?.codec, isAsPromised), (promised?.codec, true));
      expect(made?.bitrate, lessThan(128000 * mostExcess));
    }
    expect(find().logger.errors, isEmpty);
  });

  for (final (name, phone) in [('an iPhone', iphone), ('an Android phone', androidPhone)]) {
    test('what does not play on $name comes as a copy that does, in two goes', () async {
      capabilities = phone;
      final titles = await listCopied(downloads.of(account));
      if (titles.isEmpty) {
        return markTestSkipped('All films of this server play there');
      }

      for (final title in titles) {
        final isOne = title.type != BaseItemKind.season;
        final person = downloads.of(account);
        final offer = await person.look(title, isOne ? DownloadKind.title : DownloadKind.whole);
        expect(offer.unplayableCount, 0, reason: '${title.name}: ${offer.refusal}');
        source.cutAfter = offer.size ~/ 2;
        final watch = Stopwatch()..start();
        await person.add(offer);
        await untilCut();
        await restart();
        await untilHere(() => downloads.of(account).wishes.single);
        printOnFailure('${title.name} came in ${watch.elapsed}');
        for (final OfferedTitle(:item, files: _) in offer.titles) {
          final (source: file, :uri) = downloads.of(account).findFile(item.id!)!;
          if (TitleCopy.of(file) == null) {
            continue;
          }

          final kept = File.fromUri(uri);
          final tracks = await _readTracks(kept);
          final seconds = item.runTimeTicks!.ticks.inMilliseconds / Duration.millisecondsPerSecond;
          expect(tracks, hasLength(file.videoStream == null ? 1 : 2));
          expect([for (final track in tracks) track.seconds], everyElement(closeTo(seconds, 1)), reason: item.name);
          if (file.videoStream?.referenceFrameRate case final double rate) {
            expect(tracks.first.count, closeTo(seconds * rate, rate), reason: item.name);
          }
          if (Platform.environment['COPIES'] case final String folder) {
            await kept.copy('$folder/${item.name}-${name.split(' ').last}.mp4');
          }
        }
        await downloads.of(account).removeAll();
        await untilEmpty();
      }
      expect(find().logger.errors, isEmpty);
    });
  }

  test('a book comes with its file', () async {
    final books = await list(BaseItemKind.book);
    if (books.isEmpty) {
      return markTestSkipped('No books on this server');
    }

    final person = downloads.of(account);
    await person.add(await person.look(books.first, DownloadKind.title));
    await untilHere(() => person.wishes.single);
    final uri = find().client.library.getFileUri(itemId: books.first.id!);
    final files = HereFiles(files: FakeFiles(const {}), here: person, downloads: downloads);
    final file = await RemoteFile.open(files, () => uri, client: find().client);
    expect(file.length, greaterThan(0));
  });
});
