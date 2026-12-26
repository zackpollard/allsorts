import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_home.dart';
import 'fakes.dart';

void main() {
  late DownloadsContext ctx;
  late FakeHome home;
  late HereClient sut;

  setUp(() async {
    ctx = await DownloadsContext.start();
    home = ctx.home..addSeries(episodes: 4);
    await ctx.open();
    await ctx.take('s1e1');
    await ctx.take('s1e2');
    await ctx.take('season2', kind: DownloadKind.whole);
    home.requests.clear();
    sut = ctx.clientOf();
  });

  Library library() => Library(client: sut, logger: ctx.logger);
  List<String?> ids(Iterable<BaseItemDto> items) => [for (final item in items) item.id];

  group('with the server in reach', () {
    test('everything comes from there', () async {
      home.items['s1e1']!['Overview'] = 'Newer';
      expect((await ctx.run(() => library().getItem('s1e1'))).overview, 'Newer');
      expect(ids(await ctx.run(() => library().getEpisodes(seriesId: 'series', seasonId: 'season1'))), [
        's1e1',
        's1e2',
        's1e3',
        's1e4',
      ]);
      expect(sut.isAway.value, isFalse);
    });

    test('a title that is gone there is still here', () async {
      home.items.remove('s1e1');
      expect((await ctx.run(() => library().getItem('s1e1'))).id, 's1e1');
      home.items.remove('s1e3');
      await expectLater(ctx.run(() => library().getItem('s1e3')), throwsA(isA<RequestRejected>()));
    });

    test('someone the server has signed out hears that', () async {
      home.statuses['/Items/s1e1'] = 401;
      await expectLater(ctx.run(() => library().getItem('s1e1')), throwsA(isA<RequestRejected>()));
    });

    test('what is watched is told, and known here as well for later', () async {
      await ctx.run(
        () => sut.session.reportPlaybackStopped(
          body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: const Duration(minutes: 20).inTicks),
        ),
      );
      expect(home.requests, ['POST /Sessions/Playing/Stopped']);
      expect(ctx.of().find('s1e1')?.resumePosition, const Duration(minutes: 20));

      home.requests.clear();
      await ctx.run(ctx.of().refresh);
      expect(home.requests.where((request) => request.contains('UserData')), isEmpty);
    });
  });

  // Some proxies say 404 for everything while the server behind them starts again.
  group('with a 404 in the place of the server', () {
    Future<void> watch() => ctx.run(
      () => sut.session.reportPlaybackStopped(
        body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: const Duration(minutes: 20).inTicks),
      ),
    );

    test('what was watched is told once it is back', () async {
      home.statuses['/Sessions/Playing/Stopped'] = 404;
      await watch();
      home.statuses.clear();
      await ctx.run(ctx.of().refresh);
      expect(home.marks['ann/s1e1'], containsPair('PlaybackPositionTicks', const Duration(minutes: 20).inTicks));
    });

    test('a title that is gone there keeps its place here, and has it there when it comes back', () async {
      final gone = home.items.remove('s1e1')!;
      home.statuses['/Sessions/Playing/Stopped'] = 404;
      await watch();
      await ctx.run(ctx.of().refresh);
      expect(ctx.of().find('s1e1')?.resumePosition, const Duration(minutes: 20));

      home.items['s1e1'] = gone;
      await ctx.run(ctx.of().refresh);
      expect(home.marks['ann/s1e1'], containsPair('PlaybackPositionTicks', const Duration(minutes: 20).inTicks));
    });
  });

  group('with a server that is slow', () {
    late Completer<void> held;
    setUp(() {
      held = Completer();
      home.hold = (_) => held.future;
    });

    test('a title that is here waits no longer than a second', () async {
      BaseItemDto? found;
      unawaited(ctx.time.run(() async => found = await library().getItem('s1e1')));
      await ctx.time.pass(hereWait - const Duration(milliseconds: 1));
      expect(found, isNull);
      await ctx.time.pass(const Duration(milliseconds: 1));
      expect(found?.id, 's1e1');
      expect(sut.isAway.value, isFalse);
    });

    test('a list waits, because here is only some of it', () async {
      List<BaseItemDto>? found;
      unawaited(ctx.time.run(() async => found = await library().getEpisodes(seriesId: 'series', seasonId: 'season1')));
      await ctx.time.pass(const Duration(seconds: 8));
      expect(found, isNull);
      held.complete();
      await ctx.time.settle();
      expect(found, hasLength(4));
    });

    test('what is watched is noted here, and told again in case it was not heard', () async {
      unawaited(ctx.time.run(() => sut.userData.markFavoriteItem(itemId: 's1e1')));
      await ctx.time.pass(hereWait);
      expect(ctx.of().find('s1e1')?.isFavorite, isTrue);
      held.complete();
      home.hold = null;
      await ctx.run(ctx.of().refresh);
      expect(home.marks['ann/s1e1'], containsPair('IsFavorite', true));
    });

    Future<void> begin() => sut.session.reportPlaybackStart(body: PlaybackStartInfo.of(itemId: 's1e1'));

    for (final (name, look) in [('', () async => false), (' by one that was given up', () => sut.look())]) {
      test('what was begun counts once, however late that is heard$name', () async {
        unawaited(ctx.time.run(begin));
        await ctx.time.pass(hereWait);
        expect(ctx.of().find('s1e1')?.userData?.playCount, 1);
        unawaited(ctx.time.run(look));
        await ctx.time.pass(hereWait);
        held.complete();
        home.hold = null;
        await ctx.time.settle();
        await ctx.run(ctx.of().refresh);
        expect(home.marks['ann/s1e1'], containsPair('PlayCount', 1));
      });
    }

    test('what was begun and never heard counts as well', () async {
      unawaited(ctx.time.run(begin));
      await ctx.time.pass(hereWait);
      home.isAway = true;
      held.complete();
      home.hold = null;
      await ctx.time.settle();
      home.isAway = false;
      await ctx.run(sut.look);
      expect(home.marks['ann/s1e1'], containsPair('PlayCount', 1));
    });

    test('someone who looks for it finds it away, until it answers', () async {
      bool? isThere;
      unawaited(ctx.time.run(() async => isThere = await sut.look()));
      await ctx.time.pass(hereWait);
      expect((isThere, sut.isAway.value), (false, true));
      held.complete();
      await ctx.time.settle();
      expect(sut.isAway.value, isFalse);
    });
  });

  group('without the server', () {
    setUp(() async {
      home.isAway = true;
      expect(await ctx.run(sut.look), isFalse);
      home.requests.clear();
    });

    test('a title that is here is known as before, without asking', () async {
      expect((await ctx.run(() => library().getItem('s1e1'))).seriesId, 'series');
      expect((await ctx.run(() => library().getItem('series'))).type, BaseItemKind.series);
      expect(home.requests, isEmpty);
    });

    test('anything else fails at once, until it is back', () async {
      await expectLater(ctx.run(() => library().getItem('s1e3')), throwsA(isA<ServerUnreachable>()));
      await expectLater(ctx.run(() => library().getViews()), throwsA(isA<ServerUnreachable>()));
      expect(home.requests, isEmpty);

      home.isAway = false;
      expect(await ctx.run(sut.look), isTrue);
      expect((await ctx.run(() => library().getItem('s1e3'))).id, 's1e3');
    });

    test('a series has the seasons and episodes that are here', () async {
      expect(ids(await ctx.run(() => library().getSeasons('series'))), ['season1', 'season2']);
      expect(ids(await ctx.run(() => library().getEpisodes(seriesId: 'series', seasonId: 'season1'))), [
        's1e1',
        's1e2',
      ]);
      expect(ids(await ctx.run(() => library().getEpisodes(seriesId: 'series', seasonId: 'season2'))), hasLength(4));
      await expectLater(ctx.run(() => library().getSeasons('other')), throwsA(isA<ServerUnreachable>()));
    });

    test('episodes go on in their order', () async {
      final item = await ctx.run(() => library().getItem('s1e2'));
      expect(ids(await ctx.run(() => library().getFollowing(item))), ['s2e1', 's2e2', 's2e3', 's2e4']);
      expect(ids(await ctx.run(() => library().getFollowing(item, limit: 1))), ['s2e1']);
      final extras = VideoExtras(client: sut, logger: ctx.logger);
      expect(ids(await ctx.run(() => extras.getEpisodeBefore(item))), ['s1e1']);
    });

    test('a series goes on where this person was', () async {
      expect((await ctx.run(() => library().getSeriesNextUp('series')))?.id, 's1e1');
      await ctx.run(() => library().setPlayed('s1e1', isPlayed: true));
      expect((await ctx.run(() => library().getSeriesNextUp('series')))?.id, 's1e2');
      await ctx.run(
        () => sut.session.reportPlaybackStopped(
          body: PlaybackStopInfo.of(itemId: 's2e3', positionTicks: const Duration(minutes: 20).inTicks),
        ),
      );
      expect((await ctx.run(() => library().getSeriesNextUp('series')))?.id, 's2e3');
    });

    test('several titles are found by their IDs, without those that are not here', () async {
      expect(ids(await ctx.run(() => library().getItems(['s1e2', 's1e3', 's1e1']))), ['s1e2', 's1e1']);
    });

    test('a filtered list is not answered with everything', () async {
      expect(ids((await ctx.run(() => sut.library.getItems(parentId: 'season2', startIndex: 1, limit: 2))).items), [
        's2e2',
        's2e3',
      ]);
      await expectLater(
        ctx.run(() => sut.library.getItems(parentId: 'season2', searchTerm: 'x')),
        throwsA(isA<ServerUnreachable>()),
      );
    });

    test('marks count here at once, and are told when it is back', () async {
      final marks = await ctx.run(() => library().setPlayed('s1e1', isPlayed: true));
      expect(marks.played, isTrue);
      expect(marks.key, 'key-s1e1');
      expect((await ctx.run(() => library().getItem('s1e1'))).isPlayed, isTrue);
      await ctx.run(() => library().setFavorite('s1e2', isFavorite: true));
      expect(home.marks, isEmpty);

      final heard = <LibraryChange>[];
      ctx.of().changes.listen(heard.add);
      home.isAway = false;
      await ctx.time.pass(hereLookInterval);
      await ctx.run(() => library().getItem('s1e1'));
      await ctx.time.settle();
      expect(sut.isAway.value, isFalse);
      expect(home.marks['ann/s1e1'], containsPair('Played', true));
      expect(home.marks['ann/s1e2'], containsPair('IsFavorite', true));
      expect(heard, isNotEmpty);
      expect(heard.first.isAbout([ctx.of().find('s1e1')!]), isTrue);
      expect(ctx.of().find('s1e1')?.isPlayed, isTrue);
    });

    test('marks of something that is not here cannot be kept', () async {
      await expectLater(ctx.run(() => library().setPlayed('s1e3', isPlayed: true)), throwsA(isA<ServerUnreachable>()));
      await expectLater(
        ctx.run(() => library().setPlayed('season2', isPlayed: true)),
        throwsA(isA<ServerUnreachable>()),
      );
    });

    test('what was watched survives a restart, and is told then', () async {
      await ctx.run(
        () => sut.session.reportPlaybackStart(body: PlaybackStartInfo.of(itemId: 's1e1', positionTicks: 0)),
      );
      await ctx.run(
        () => sut.session.reportPlaybackStopped(
          body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: const Duration(minutes: 20).inTicks),
        ),
      );
      final at = ctx.now();
      await ctx.time.pass(const Duration(hours: 5));
      await ctx.restart();
      expect(ctx.of().find('s1e1')?.resumePosition, const Duration(minutes: 20));

      home.isAway = false;
      await ctx.run(ctx.downloads.refresh);
      expect(home.marks['ann/s1e1'], {
        'PlaybackPositionTicks': const Duration(minutes: 20).inTicks,
        'PlayCount': 1,
        'LastPlayedDate': at.toUtc().toIso8601String(),
      });
      home.requests.clear();
      await ctx.run(ctx.downloads.refresh);
      expect(home.requests.where((request) => request.startsWith('POST')), isEmpty);
    });

    test('an episode that was seen before and is only looked at stays seen everywhere', () async {
      home.mark('s1e1', {'Played': true, 'PlayCount': 1, 'LastPlayedDate': '2025-01-01T00:00:00.000Z'});
      home.isAway = false;
      await ctx.run(ctx.of().refresh);
      home.isAway = true;
      final before = {...home.marks['ann/s1e1']!};
      await ctx.run(() => sut.session.reportPlaybackStart(body: PlaybackStartInfo.of(itemId: 's1e1')));
      await ctx.run(
        () => sut.session.reportPlaybackStopped(
          body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: const Duration(seconds: 10).inTicks),
        ),
      );
      expect(ctx.of().find('s1e1')?.isPlayed, isTrue);
      home.isAway = false;
      await ctx.run(ctx.of().refresh);
      expect(home.marks['ann/s1e1'], before);
    });

    test('what was watched later elsewhere is known here in the end', () async {
      await ctx.run(
        () => sut.session.reportPlaybackStopped(
          body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: const Duration(minutes: 20).inTicks),
        ),
      );
      await ctx.time.pass(const Duration(hours: 1));
      home
        ..mark('s1e1', {
          'PlaybackPositionTicks': const Duration(minutes: 40).inTicks,
          'LastPlayedDate': ctx.now().toUtc().toIso8601String(),
        })
        ..isAway = false;
      await ctx.run(ctx.of().refresh);
      expect(ctx.of().find('s1e1')?.resumePosition, const Duration(minutes: 40));
      await ctx.restart();
      expect(ctx.of().find('s1e1')?.resumePosition, const Duration(minutes: 40));
    });

    test('a video that never started leaves no trace', () async {
      await expectLater(
        ctx.run(() => sut.session.reportPlaybackStopped(body: PlaybackStopInfo.of(itemId: 's1e1', failed: true))),
        throwsA(isA<ServerUnreachable>()),
      );
      expect(ctx.of().find('s1e1')?.userData?.lastPlayedDate, isNull);
    });

    test('it is looked for again, but not all the time', () async {
      for (var second = 0; second < 12; second++) {
        await ctx.run(() => library().getItem('s1e1'));
        await ctx.time.pass(const Duration(seconds: 1));
      }
      expect(home.requests, ['GET /GetUtcTime', 'GET /GetUtcTime']);
    });
  });

  group('what belongs to a title', () {
    setUp(() async {
      home
        ..add({'Id': 'song', 'Type': 'Audio', 'HasLyrics': true}, bytes: 100)
        ..source.files['/Audio/song/Lyrics'] = utf8.encode('{"Lyrics": [{"Text": "La"}]}');
      await ctx.take('song');
      home.isAway = true;
    });

    test('is read from here as if the server had sent it', () async {
      final lyrics = await ctx.run(() => sut.lyric.getLyrics(itemId: 'song'));
      expect(lyrics.lyrics.single.text, 'La');
    });

    test('is asked for when it cannot be read', () async {
      ctx.folder.files['srv-Audio-song-Lyrics'] = utf8.encode('{');
      await expectLater(ctx.run(() => sut.lyric.getLyrics(itemId: 'song')), throwsA(isA<ServerUnreachable>()));
      expect(ctx.logger.errors.single, contains('A copy cannot be read'));
    });
  });

  group('a film whose tracks the server counts anew, since there are subtitles beside it', () {
    Map<String, Object?> words(int index, String language, {String? beside}) => {
      'Type': 'Subtitle',
      'Codec': 'srt',
      'Index': index,
      'Language': language,
      'IsTextSubtitleStream': true,
      'IsExternal': beside != null,
      'Path': ?beside,
    };

    void addFilm(List<Map<String, Object?>> subtitles, {int bytes = 100}) {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: bytes);
      ((home.items['film']!['MediaSources']! as List<Object?>).single! as Map<String, Object?>)['MediaStreams'] = [
        ...subtitles.where((track) => track['IsExternal'] == true),
        {'Type': 'Video', 'Codec': 'h264', 'Index': subtitles.length - 2},
        ...subtitles.where((track) => track['IsExternal'] == false),
      ];
      home.source.files.removeWhere((path, _) => path.contains('/Subtitles/'));
      for (final track in subtitles) {
        final path = Subtitles.pathOf(itemId: 'film', sourceId: 'film', index: track['Index']! as int);
        home.source.files[Uri.parse(path).path] = utf8.encode(track['Language']! as String);
      }
    }

    Future<String> read(int index) async {
      final uri = Uri.parse('http://home${Subtitles.pathOf(itemId: 'film', sourceId: 'film', index: index)}');
      final files = HereFiles(files: FakeFiles(const {}), here: ctx.of(), downloads: ctx.downloads);
      return utf8.decode((await files.read(uri, authorization: '', start: 0, end: 100)).bytes);
    }

    setUp(() async {
      addFilm([words(1, 'eng'), words(2, 'deu')]);
      await ctx.take('film');
    });

    test('has the subtitles by their new numbers here as well, and the new ones', () async {
      expect((await read(1), await read(2)), ('eng', 'deu'));
      addFilm([words(0, 'fra', beside: '/film.srt'), words(2, 'eng'), words(3, 'deu')]);
      final size = ctx.folder.log.length;
      await ctx.run(() => library().getItem('film'));
      expect((await read(0), await read(2), await read(3)), ('fra', 'eng', 'deu'));
      expect(ctx.of().findFile('film')?.source.mediaStreams, hasLength(4));

      home.isAway = true;
      expect((await ctx.run(() => library().getItem('film'))).mediaSources.single.mediaStreams, hasLength(4));
      expect(ctx.folder.log.skip(size).where((entry) => entry.contains('srv-film.mkv')), isEmpty);
    });

    test('stays as it is when the server has another file by then', () async {
      addFilm([words(0, 'fra', beside: '/film.srt'), words(2, 'eng'), words(3, 'deu')], bytes: 200);
      await ctx.run(() => library().getItem('film'));
      expect((await read(1), await read(2)), ('eng', 'deu'));
    });

    test('is written down once', () async {
      addFilm([words(0, 'fra', beside: '/film.srt'), words(2, 'eng'), words(3, 'deu')]);
      await ctx.run(() => library().getItem('film'));
      final done = ctx.folder.log.length;
      await ctx.run(() => library().getItem('film'));
      expect(ctx.folder.log.skip(done).where((entry) => entry.startsWith('write')), isEmpty);
    });
  });

  group('files', () {
    test('that are here are read from here, others from the server', () async {
      final others = FakeFiles({'/Items/other/File': utf8.encode('other')});
      final files = HereFiles(files: others, here: ctx.of(), downloads: ctx.downloads);
      final uri = Uri.parse('https://elsewhere/base/Items/series/Images/Primary?tag=p&fillWidth=300');
      expect(files.isHere(uri), isTrue);
      final part = await files.read(uri, authorization: '', start: 2, end: 6);
      expect(part.bytes, home.source.files['/Items/series/Images/Primary']!.sublist(2, 6));
      expect((part.start, part.total), (2, 10));
      expect(others.asked, isEmpty);

      final other = Uri.parse('http://home/Items/other/File');
      expect(files.isHere(other), isFalse);
      expect((await files.read(other, authorization: '', start: 0, end: 5)).total, 5);
    });

    test('that are here need no way to the server', () async {
      final addresses = KnownAddresses([
        homeAddress,
        Uri.parse('http://other'),
      ], check: (_) async => const ServerUnreachable('gone', wasHeard: false));
      final files = HereFiles(files: FakeFiles(const {}), here: ctx.of(), downloads: ctx.downloads);
      final file = await RemoteFile.open(
        files,
        () => Uri.parse('http://home/Items/series/Images/Primary'),
        client: ctx.newClient(addresses),
      );
      expect(file.length, 10);
      await expectLater(
        RemoteFile.open(files, () => Uri.parse('http://home/Items/x/File'), client: ctx.newClient(addresses)),
        throwsA(isA<ServerUnreachable>()),
      );
    });
  });

  test('one question that failed keeps nobody from the next one, and has it looked for', () async {
    home.hold = (request) => request.uri.path == '/UserViews' ? throw const ServerUnreachable('took too long') : null;
    await expectLater(ctx.run(() => library().getViews()), throwsA(isA<ServerUnreachable>()));
    await ctx.time.settle();
    expect(home.requests, contains('GET /GetUtcTime'));
    expect(sut.isAway.value, isFalse);
    expect((await ctx.run(() => library().getItem('s1e3'))).id, 's1e3');
  });

  group('one question that always fails', () {
    late List<bool> changes;
    setUp(() {
      home.hold = (request) => request.uri.path == '/UserViews' ? throw const ServerUnreachable('504') : null;
      changes = [];
      sut.isAway.listen(changes.add);
    });

    Future<void> ask() => expectLater(ctx.run(() => library().getViews()), throwsA(isA<ServerUnreachable>()));

    test('is no reason to take the server for away, so nothing is loaded again', () async {
      for (var i = 0; i < 3; i++) {
        await ask();
        await ctx.time.settle();
      }
      expect(changes, isEmpty);
      expect(home.requests.where((request) => request != 'GET /UserViews'), everyElement('GET /GetUtcTime'));
    });

    test('is none either with a server that takes a while to say that it is there', () async {
      final fails = home.hold!;
      home.hold = (request) => fails(request) ?? ctx.time.run(() => Future<void>.delayed(hereWait * 2));
      await ask();
      await ctx.time.pass(hereWait * 3);
      expect(changes, isEmpty);
    });

    test('is one when the server says nothing else', () async {
      home.isAway = true;
      await ask();
      await ctx.time.settle();
      expect(changes, [true]);
    });

    test('is one when the server is silent, after a moment', () async {
      final fails = home.hold!;
      home.hold = (request) => fails(request) ?? Completer<void>().future;
      await ask();
      await ctx.time.pass(hereDoubt);
      expect(changes, [true]);
    });
  });

  test('what a server that is there did not hear is told right after', () async {
    home.hold = (request) =>
        request.uri.path == '/Sessions/Playing/Stopped' ? throw const ServerUnreachable('502') : null;
    await ctx.run(
      () => sut.session.reportPlaybackStopped(
        body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: const Duration(minutes: 20).inTicks),
      ),
    );
    await ctx.time.settle();
    expect(home.marks['ann/s1e1'], containsPair('PlaybackPositionTicks', const Duration(minutes: 20).inTicks));
    expect(ctx.of().hasUntold, isFalse);
  });

  test('someone who has nothing here is never kept from the server', () async {
    await ctx.run(ctx.of().removeAll);
    home.isAway = true;
    await expectLater(ctx.run(() => library().getItem('s1e1')), throwsA(isA<ServerUnreachable>()));
    home.isAway = false;
    expect((await ctx.run(() => library().getItem('s1e1'))).id, 's1e1');
  });
}
