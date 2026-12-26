import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fake_home.dart';

void main() {
  late DownloadsContext ctx;
  late FakeHome home;

  Future<void> begin({List<String> people = const ['ann']}) async {
    ctx = await DownloadsContext.start(people: people);
    home = ctx.home;
    await ctx.open();
  }

  setUp(begin);

  DownloadWish wishOf(String id, [String name = 'ann']) =>
      ctx.of(name).wishes.singleWhere((wish) => wish.item.id == id);

  group('taking along', () {
    test('a film brings its file, what is shown with it, and all that is known of it', () async {
      home
        ..add({
          'Id': 'film',
          'Type': 'Movie',
          'Overview': 'Long ago',
          'ImageTags': {'Primary': 'p'},
        }, bytes: 1000)
        ..addFile('/Items/film/Images/Primary', 20)
        ..addFile('/MediaSegments/film', 5);
      await ctx.take('film');

      expect(ctx.folder.files.keys, {
        'wish-srv-ann-title-film.json',
        'srv-film.mkv',
        'srv-Items-film-Images-Primary',
        'srv-MediaSegments-film',
      });
      expect(ctx.file('srv-film.mkv'), home.source.files['/Items/film/Download']);
      expect(ctx.of().find('film')?.overview, 'Long ago');
      expect(ctx.of().findFile('film')?.uri, Uri.parse('file:///kept/srv-film.mkv'));
      expect(ctx.of().sumUp(wishOf('film')), (
        here: 1,
        count: 1,
        received: 1000,
        total: 1000,
        phase: FetchPhase.done,
        problem: null,
      ));
    });

    test('a film in two parts brings both', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie', 'PartCount': 2}, bytes: 100)
        ..add({'Id': 'rest', 'Type': 'Movie', 'PartOf': 'film'}, bytes: 100);
      await ctx.take('film');
      expect(ctx.files, {'srv-film.mkv', 'srv-rest.mkv'});
      expect([for (final title in wishOf('film').titles) title.id], ['film', 'rest']);
    });

    test('a season brings every episode in order, and what they belong to', () async {
      home.addSeries(episodes: 3);
      await ctx.take('season1', kind: DownloadKind.whole);
      expect(home.source.asked.where((entry) => entry.contains('Download')), [
        '0 /Items/s1e1/Download',
        '0 /Items/s1e2/Download',
        '0 /Items/s1e3/Download',
      ]);
      expect(ctx.of().find('series')?.type, BaseItemKind.series);
      expect(ctx.of().find('season1')?.type, BaseItemKind.season);
      expect(ctx.file('srv-Items-series-Images-Primary'), isNotNull);
      expect(ctx.of().find('season2'), isNull);
    });

    test('an album of 500 songs brings them all, three at a time, with one picture', () async {
      home
        ..addAlbum(500)
        ..source.hold = () => Future.microtask(() {});
      await ctx.take('album', kind: DownloadKind.whole);
      await pumpEventQueue(times: 5000);
      expect(ctx.files, hasLength(500));
      expect(home.source.busiest, lessThanOrEqualTo(FetchLane.songs.atOnce + FetchLane.extras.atOnce));
      expect(home.source.asked.where((entry) => entry.contains('Images')), hasLength(1));
      expect(ctx.of().sumUp(wishOf('album')).here, 500);
      expect(ctx.of().find('artist'), isNotNull);
      // Written down once, and not again with every song.
      expect(ctx.folder.log.where((entry) => entry.startsWith('write wish')), hasLength(1));
    });

    test('a playlist brings its songs in its order, however many there are', () async {
      home
        ..addAlbum(230)
        ..add({'Id': 'list', 'Type': 'Playlist'})
        ..playlists['list'] = [for (var song = 230; song > 0; song--) 'song$song'];
      await ctx.take('list', kind: DownloadKind.whole);
      final titles = wishOf('list').titles;
      expect(titles, hasLength(230));
      expect((titles.first.id, titles.last.id), ('song230', 'song1'));
    });

    test('a book brings the file it is read from', () async {
      home
        ..items['book'] = {'Id': 'book', 'Type': 'Book', 'Path': '/books/One.epub'}
        ..addFile('/Items/book/Download', 300);
      await ctx.take('book');
      expect(ctx.files, {'srv-book.epub'});
      expect(ctx.of().findCopy(Uri.parse('http://home/Items/book/File')), 'srv-book.epub');
    });

    test('says before what it would take', () async {
      home
        ..addSeries(episodes: 3, bytes: 1000)
        ..policy = {'EnableVideoPlaybackTranscoding': false}
        ..items['s1e2']!['MediaSources'] = [wmvOf('s1e2', 5000)];
      await ctx.take('s1e1');
      final offer = await ctx.run(() => ctx.of().look(BaseItemDto(home.items['season1']!), DownloadKind.whole));
      expect(offer.titles, hasLength(3));
      expect((offer.unplayableCount, offer.refusal), (1, CopyRefusal.notAllowed));
      // One is here, and one does not come.
      expect(offer.size, 1000);
      expect(offer.room, lessThan(ctx.folder.space - roomToKeep));
      expect(offer.isAllowed, isTrue);
      expect(ctx.of().wishes, hasLength(1));
    });

    test('says of several things together what they would take, each title once', () async {
      home
        ..addSeries(episodes: 4, bytes: 1000)
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 500)
        ..mark('s1e1', {'Played': true});
      final chosen = [
        for (final id in ['film', 'series', 's1e2']) BaseItemDto(home.items[id]!),
      ];
      final offers = await ctx.run(() => ctx.of().lookAll(chosen));
      expect(offers.map((offer) => (offer.kind, offer.titles.length)), [
        (DownloadKind.title, 1),
        (DownloadKind.next, 3),
        (DownloadKind.title, 1),
      ]);

      final all = DownloadOffer.sumUp(offers);
      expect(all.titles.map((title) => title.item.id), ['film', 's1e2', 's1e3', 's1e4']);
      expect((all.size, all.room, all.isAllowed), (3500, offers.first.room, true));
      expect(DownloadOffer.sumUp([offers.first]), offers.first);
    });

    test('leaves out of a season what does not play here', () async {
      home
        ..addSeries(episodes: 2)
        ..policy = {'EnableVideoPlaybackTranscoding': false}
        ..items['s1e2']!['MediaSources'] = [wmvOf('s1e2', 100)];
      await ctx.take('season1', kind: DownloadKind.whole);
      expect(ctx.files, {'srv-s1e1.mkv'});
    });

    test('brings no film that does not play here, not even for someone who asked for just that', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'})
        ..policy = {'EnableVideoPlaybackTranscoding': false}
        ..items['film']!['MediaSources'] = [wmvOf('film', 100)];
      await ctx.take('film');
      expect(ctx.of().wishes, isEmpty);
      expect(ctx.files, isEmpty);
    });

    test('takes the version someone chose, with the chapters of that one', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      final small = {
        'Id': 'small',
        'Container': 'mp4',
        'Size': 50,
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'h264'},
        ],
      };
      (home.items['film']!['MediaSources']! as List<Object?>).add(small);
      home
        ..add({
          'Id': 'small',
          'Type': 'Movie',
          'Chapters': [
            {'Name': 'Its own', 'StartPositionTicks': 0},
          ],
        })
        ..addFile('/Items/small/Download', 50);

      final person = ctx.of();
      await ctx.run(() async {
        final offer = await person.look(BaseItemDto(home.items['film']!), DownloadKind.title);
        await person.add(offer, file: offer.titles.single.files.last.source);
      });
      expect(ctx.files, {'srv-small.mp4'});
      expect(person.find('film')?.chapters.single.name, 'Its own');
      expect(person.findFile('film')?.source.id, 'small');
    });

    test('puts another version in the place of the one that is here', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      home.items['film']!['MediaSources'] = [
        {
          'Id': 'better',
          'Container': 'mkv',
          'Size': 200,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'h264'},
          ],
        },
      ];
      home.addFile('/Items/better/Download', 200);
      await ctx.take('film');
      expect(ctx.of().wishes, hasLength(1));
      expect(ctx.files, {'srv-better.mkv'});
    });

    test('puts another file in the place of the one that is here, also under the same name', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 200);
      final offer = await ctx.run(() => ctx.of().look(BaseItemDto(home.items['film']!), DownloadKind.title));
      expect((offer.titles.single.isHere, offer.size), (false, 200));
      await ctx.run(() => ctx.of().add(offer));
      expect(ctx.file('srv-film.mkv'), bytesOf(200));
    });

    test('does nothing that the server does not allow', () async {
      home
        ..addSeries(episodes: 2)
        ..items['s1e1']!['CanDownload'] = false;
      await ctx.take('season1', kind: DownloadKind.whole);
      expect(ctx.files, {'srv-s1e2.mkv'});

      home.items['s1e2']!['CanDownload'] = false;
      final offer = await ctx.run(() => ctx.of().look(BaseItemDto(home.items['season1']!), DownloadKind.whole));
      expect(offer.isAllowed, isFalse);
      await ctx.take('s1e1');
      expect(ctx.of().wishes, hasLength(1));
    });

    test('says when the server cannot be asked', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
        ..isAway = true;
      await expectLater(ctx.take('film'), throwsA(isA<ServerUnreachable>()));
      expect(ctx.of().wishes, isEmpty);
    });

    test('says when there is no room even for the facts', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      ctx.folder.failure = const NoRoomLeft();
      await expectLater(ctx.take('film'), throwsA(isA<NoRoomLeft>()));
      ctx.folder.failure = null;
      expect(ctx.of().wishes, isEmpty);
    });

    test('goes over a costly network only when that is allowed, and that can change', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
        ..isAway = false;
      final orders = <List<FetchOrder>>[];
      ctx
        ..fetcher = _Recorder(orders)
        ..downloads = ctx.newDownloads();
      await ctx.open();
      await ctx.take('film');
      expect(orders.last, isNotEmpty);
      expect(orders.last.map((order) => order.mayCost), everyElement(isFalse));

      await ctx.run(() => ctx.of().allowCost(wishOf('film'), isAllowed: true));
      expect(orders.last.map((order) => order.mayCost), everyElement(isTrue));
      expect(orders.last.map((order) => '${order.uri}'), everyElement(isNot(contains('ann'))));
      expect(orders.last.first.authorization, contains('ann'));
    });

    test('follows what holds for all, also when it is on its way already, unless somebody chose for one', () async {
      for (final id in ['film', 'other', 'third']) {
        home.add({'Id': id, 'Type': 'Movie'}, bytes: 100);
      }
      final orders = <List<FetchOrder>>[];
      ctx
        ..fetcher = _Recorder(orders)
        ..downloads = ctx.newDownloads();
      await ctx.open();
      await ctx.take('film');
      await ctx.take('other', mayCost: true);
      await ctx.take('third');
      await ctx.run(() => ctx.of().allowCost(wishOf('third'), isAllowed: false));
      Map<String, bool> list() => {
        for (final order in orders.last)
          if (order.lane == FetchLane.videos) order.name: order.mayCost,
      };
      expect(list(), {'srv-film.mkv': false, 'srv-other.mkv': true, 'srv-third.mkv': false});

      ctx.device.downloadsMayCost.value = true;
      await ctx.time.settle();
      expect(list(), {'srv-film.mkv': true, 'srv-other.mkv': true, 'srv-third.mkv': false});
      expect(ctx.of().wishes.map(ctx.downloads.mayCost), [true, true, false]);

      ctx.device.downloadsMayCost.value = false;
      await ctx.time.settle();
      expect(list(), {'srv-film.mkv': false, 'srv-other.mkv': true, 'srv-third.mkv': false});
    });

    test('knows no less of a title once a costly network is allowed', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      final wish = wishOf('film');
      home.mark('film', {'IsFavorite': true});
      await ctx.run(ctx.of().refresh);
      await ctx.run(() => ctx.of().allowCost(wish, isAllowed: true));
      expect(ctx.of().find('film')?.isFavorite, isTrue);
    });
  });

  group('after a restart', () {
    test('everything is still here, and nothing is asked again', () async {
      home.addSeries(episodes: 2);
      await ctx.take('season1', kind: DownloadKind.whole);
      final asked = [...home.source.asked.where((entry) => entry.contains('Download'))];
      home.requests.clear();
      await ctx.restart();

      expect(home.requests, isEmpty);
      expect(home.source.asked.where((entry) => entry.contains('Download')), asked);
      expect(wishOf('season1').titles, hasLength(2));
      expect(ctx.of().sumUp(wishOf('season1')).phase, FetchPhase.done);
      expect(ctx.of().find('s1e1')?.seriesId, 'series');
    });

    for (final at in [0, 1, 400, 999]) {
      test('in the middle of a film it goes on from byte $at', () async {
        home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000);
        home.source
          ..chunk = 1
          ..cutAfter = at;
        await ctx.take('film');
        await pumpEventQueue(times: 3000);
        expect(ctx.of().sumUp(wishOf('film')).received, at);
        expect(ctx.files, isEmpty);

        home.source
          ..chunk = 100
          ..cutAfter = null;
        await ctx.restart();
        expect(home.source.asked.where((entry) => entry.contains('Download')).last, '$at /Items/film/Download');
        expect(ctx.file('srv-film.mkv'), home.source.files['/Items/film/Download']);
      });
    }

    test('in the middle of an album only the rest comes', () async {
      home
        ..addAlbum(10)
        ..source.hold = () =>
            home.source.asked.where((entry) => entry.contains('Download')).length > 5 ? Completer<void>().future : null;
      await ctx.take('album', kind: DownloadKind.whole);
      final here = ctx.of().sumUp(wishOf('album')).here;
      expect(here, inInclusiveRange(1, 9));

      home.source
        ..hold = null
        ..asked.clear();
      await ctx.restart();
      expect(home.source.asked.where((entry) => entry.contains('Download')), hasLength(10 - here));
      expect(ctx.of().sumUp(wishOf('album')).phase, FetchPhase.done);
    });

    test('an album of 500 songs is all there', () async {
      home
        ..addAlbum(500)
        ..source.chunk = 10000;
      await ctx.take('album', kind: DownloadKind.whole);
      await pumpEventQueue(times: 5000);
      home.source.asked.clear();
      await ctx.restart();
      expect(ctx.of().sumUp(wishOf('album')).here, 500);
      expect(home.source.asked, isEmpty);
    });

    test('a file that is gone comes again', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      ctx.folder.files.remove('srv-film.mkv');
      await ctx.restart();
      expect(ctx.files, {'srv-film.mkv'});
    });

    test('files that nobody wants go, whatever they are', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      ctx.folder.files.addAll({
        'srv-other.mkv': bytesOf(10),
        'srv-other.mkv.100.part': bytesOf(5),
        'srv-Items-other-Images-Primary': bytesOf(3),
      });
      await ctx.restart();
      expect(ctx.folder.files.keys, {'wish-srv-ann-title-film.json', 'srv-film.mkv'});
    });

    test('a wish that makes no sense goes with its files, and the others stay', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
        ..add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      await ctx.take('other');
      ctx.folder.files['wish-srv-ann-title-film.json'] = utf8.encode('{"account": "srv/ann", "wish": {"ki');
      await ctx.restart();
      expect(ctx.files, {'srv-other.mkv'});
      expect(ctx.logger.errors.single, contains('A wish cannot be read'));
    });

    test('a folder that cannot be read loses nothing', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      final before = {...ctx.folder.files};
      ctx.folder.failReads = true;
      await expectLater(ctx.restart(), throwsException);
      ctx.folder.failReads = false;
      expect(ctx.folder.files, before);
      await ctx.restart();
      expect(ctx.of().wishes, hasLength(1));
    });

    group('with a folder that could not be read at first', () {
      setUp(() async {
        home
          ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
          ..add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
        await ctx.take('film');
        ctx.folder.failReads = true;
        await expectLater(ctx.restart(), throwsException);
      });

      test('everything is here once it can be', () async {
        ctx.folder.failReads = false;
        await ctx.open();
        expect(ctx.of().wishes, hasLength(1));
        expect(ctx.of().findFile('film'), isNotNull);
      });

      test('another film comes on top of what is here', () async {
        ctx.folder.failReads = false;
        await ctx.take('other');
        expect(ctx.files, {'srv-film.mkv', 'srv-other.mkv'});
        expect(ctx.of().wishes, hasLength(2));
      });

      test('nothing goes when the server moves, whether it can be read by then or not', () async {
        final before = {...ctx.folder.files};
        await ctx.run(() => ctx.of().look(BaseItemDto(home.items['other']!), DownloadKind.title));
        for (final host in ['there', 'elsewhere']) {
          await ctx.run(() async => ctx.accounts.addressesOf('srv')!.moveTo(Uri.parse('https://$host.example')));
          expect(ctx.folder.files, before);
          ctx.folder.failReads = false;
        }
      });

      test('nothing can be added as long as it cannot be', () async {
        final before = {...ctx.folder.files};
        await expectLater(ctx.take('other'), throwsException);
        expect(ctx.folder.files, before);
      });
    });

    test('what became of a file meanwhile is known at once', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      home.source.isAway = true;
      await ctx.take('film');
      final recorder = _Recorder([])
        ..remembered = const [
          FetchReport(
            name: 'srv-film.mkv',
            phase: FetchPhase.waiting,
            received: 40,
            total: 100,
            problem: FetchProblem.costlyNetwork,
          ),
        ];
      ctx
        ..fetcher = recorder
        ..downloads = ctx.newDownloads();
      await ctx.open();
      final sum = ctx.of().sumUp(wishOf('film'));
      expect((sum.received, sum.total, sum.problem), (40, 100, FetchProblem.costlyNetwork));
      expect(sum.phase, FetchPhase.waiting);

      // Done by somebody else, while the app watches.
      final revision = ctx.downloads.revision.value;
      recorder.told.add(const FetchReport(name: 'srv-film.mkv', phase: FetchPhase.done, received: 100, total: 100));
      expect(ctx.of().sumUp(wishOf('film')).phase, FetchPhase.done);
      expect(ctx.downloads.revision.value, greaterThan(revision));
    });
  });

  test('a film waits where it is when someone has it wait, also after a restart, and then goes on', () async {
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000);
    home.source.cutAfter = 400;
    await ctx.take('film');
    final sut = ctx.of();
    await ctx.run(() => sut.pause(wishOf('film'), isPaused: true));
    home.source.cutAfter = null;
    await ctx.restart();
    final (:phase, :problem, :received, count: _, here: _, total: _) = ctx.of().sumUp(wishOf('film'));
    expect((phase, problem, received), (FetchPhase.waiting, null, 400));
    expect(ctx.files, isEmpty);

    await ctx.run(() => ctx.of().pause(wishOf('film'), isPaused: false));
    expect(ctx.files, {'srv-film.mkv'});
    expect(ctx.of().sumUp(wishOf('film')).phase, FetchPhase.done);
  });

  test('says how long the rest takes once it has come for a while', () async {
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 4000);
    final fetcher = _Recorder([]);
    ctx
      ..fetcher = fetcher
      ..downloads = ctx.newDownloads();
    await ctx.open();
    await ctx.take('film');
    Duration? left() => ctx.of().getTimeLeft(wishOf('film'));
    Future<void> come(int received, {FetchPhase phase = FetchPhase.running}) async {
      await ctx.time.pass(const Duration(seconds: 2));
      fetcher.told.add(FetchReport(name: 'srv-film.mkv', phase: phase, received: received, total: 4000));
    }

    await come(0);
    await come(200);
    expect(left(), isNull);
    await come(400);
    expect(left(), const Duration(seconds: 36));

    // Slower for long enough that nothing else counts.
    for (var received = 410; received <= 600; received += 10) {
      await come(received);
    }
    expect(left(), const Duration(seconds: 680));

    await come(600, phase: FetchPhase.waiting);
    expect(left(), isNull);
  });

  test('says it as well while the server takes longer for a piece than the speed is taken over', () async {
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 4000);
    final fetcher = _Recorder([]);
    ctx
      ..fetcher = fetcher
      ..downloads = ctx.newDownloads();
    await ctx.open();
    await ctx.take('film');
    for (final received in [0, 100, 200]) {
      await ctx.time.pass(const Duration(seconds: 30));
      fetcher.told.add(FetchReport(name: 'srv-film.mkv', phase: FetchPhase.running, received: received, total: 4000));
    }
    expect(ctx.of().getTimeLeft(wishOf('film')), const Duration(minutes: 19));
  });

  test('a film that one of two people has wait comes for the other', () async {
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000);
    await begin(people: ['ann', 'ben']);
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000);
    final orders = <List<FetchOrder>>[];
    ctx
      ..fetcher = _Recorder(orders)
      ..downloads = ctx.newDownloads();
    await ctx.open();
    await ctx.take('film');
    await ctx.run(() => ctx.of().pause(wishOf('film'), isPaused: true));
    expect(orders.last.map((order) => order.isPaused), everyElement(isTrue));
    await ctx.take('film', by: 'ben');
    expect(orders.last.map((order) => order.isPaused), everyElement(isFalse));
  });

  test('what was on a card is missing without it, and back with it', () async {
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
    await ctx.take('film');
    final file = ctx.folder.files.remove('srv-film.mkv')!;
    ctx.folder.isGone = true;
    await ctx.run(ctx.downloads.recount);
    expect(ctx.of().titles, isEmpty);
    expect(ctx.of().sumUp(wishOf('film')).problem, FetchProblem.placeGone);

    ctx.folder
      ..isGone = false
      ..files['srv-film.mkv'] = file;
    await ctx.run(ctx.downloads.recount);
    expect(ctx.of().titles.single.id, 'film');
    expect(home.source.asked.where((question) => question.contains('Download')), hasLength(1));
  });

  group('a card that is taken out while files go to the device', () {
    const film = 'srv-film.mkv';
    late Uint8List file;
    Iterable<String> questions() => home.source.asked.where((question) => question.contains('Download'));
    setUp(() async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      file = ctx.folder.files.remove(film)!;
      ctx.folder.away.add(film);
      await ctx.run(ctx.downloads.recount);
    });

    test('has what is on it waited for, and not fetched once more', () async {
      for (final again in [false, true]) {
        if (again) {
          await ctx.restart();
        }
        await ctx.time.pass(const Duration(hours: 5));
        expect(ctx.of().titles, isEmpty);
        final sum = ctx.of().sumUp(wishOf('film'));
        expect((sum.phase, sum.problem), (FetchPhase.waiting, FetchProblem.placeGone));
      }

      ctx.folder
        ..away.clear()
        ..files[film] = file;
      await ctx.run(ctx.downloads.recount);
      expect(ctx.of().titles.single.id, 'film');
      expect(questions(), hasLength(1));
    });

    test('is not waited for by somebody who takes the title along anew', () async {
      await ctx.run(() => ctx.of().remove(wishOf('film')));
      expect(ctx.folder.away, isEmpty);
      await ctx.take('film');
      expect(ctx.of().titles.single.id, 'film');
      expect(questions(), hasLength(2));
    });
  });

  test('what is here stands together by what it belongs to, the last one first', () async {
    home
      ..addSeries(episodes: 2)
      ..addAlbum(2, bytes: 30)
      ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 70);
    await ctx.take('s2e1');
    await ctx.time.pass(const Duration(minutes: 1));
    await ctx.take('season1', kind: DownloadKind.whole);
    await ctx.time.pass(const Duration(minutes: 1));
    await ctx.take('album', kind: DownloadKind.whole);
    await ctx.time.pass(const Duration(minutes: 1));
    await ctx.take('s1e1');
    await ctx.time.pass(const Duration(minutes: 1));
    await ctx.take('film');
    await ctx.run(() => ctx.clientOf().userData.markPlayedItem(itemId: 'film'));

    expect(
      [
        for (final group in groupTitles(ctx.of()))
          (group.item.id, group.titles.map((title) => title.id).join(' '), group.size, group.isHolder, group.isHeard),
      ],
      [
        ('film', 'film', 70, false, false),
        ('series', 's1e1 s1e2 s2e1', 300, true, false),
        ('album', 'song1 song2', 60, true, true),
      ],
    );
    expect(groupTitles(ctx.of()).map((group) => group.isWatched), [true, false, false]);
  });

  test('tells how it stands with one thing', () async {
    home
      ..addSeries(episodes: 2)
      ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
    home.source.statuses['/Items/s1e2/Download'] = 503;
    await ctx.take('season1', kind: DownloadKind.whole);
    FetchPhase? phaseOf(String id) => ctx.of().progressOf(BaseItemDto(home.items[id]!))?.phase;
    expect(phaseOf('s1e1'), FetchPhase.done);
    expect(phaseOf('s1e2'), isNot(FetchPhase.done));
    expect(phaseOf('season1'), isNot(FetchPhase.done));
    expect((phaseOf('film'), phaseOf('series')), (null, null));
  });

  group('taking away', () {
    setUp(() async {
      home.addSeries(episodes: 3);
      await ctx.take('season1', kind: DownloadKind.whole);
      await ctx.take('s1e1');
    });

    test('an episode by itself leaves it with its season', () async {
      await ctx.run(() => ctx.of().remove(wishOf('s1e1')));
      expect(ctx.files, hasLength(3));
      expect(ctx.of().wishes.single.item.id, 'season1');
    });

    test('some titles takes them from everything they were chosen with', () async {
      await ctx.run(() => ctx.of().removeTitles({'s1e1', 's1e2'}));
      expect(ctx.files, {'srv-s1e3.mkv'});
      expect([for (final title in ctx.of().wishes.single.titles) title.id], ['s1e3']);
      await ctx.restart();
      expect(ctx.files, {'srv-s1e3.mkv'});
    });

    test('the last episode takes the season with it', () async {
      await ctx.run(() => ctx.of().removeTitles({'s1e1', 's1e2', 's1e3'}));
      expect(ctx.of().wishes, isEmpty);
      expect(ctx.folder.files, isEmpty);
    });

    test('everything leaves nothing behind', () async {
      await ctx.run(ctx.of().removeAll);
      expect(ctx.folder.files, isEmpty);
      expect(ctx.of().titles, isEmpty);
    });

    test('everything takes along what becomes whole while the rest goes', () async {
      final whole = Completer<void>();
      final gone = Completer<void>();
      ctx.folder.hold = (what) => what == 'rename' ? whole.future : gone.future;
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000);
      await ctx.take('film');
      expect(ctx.folder.log.last, 'rename srv-film.mkv.1000.part');
      await ctx.run(() async {
        final removed = ctx.of().removeAll();
        await ctx.time.settle();
        whole.complete();
        await ctx.time.settle();
        gone.complete();
        await removed;
      });
      expect(ctx.folder.files, isEmpty);
    });

    test('watched ones finds those, here or elsewhere', () async {
      expect(ctx.of().watched, isEmpty);
      home.mark('s1e2', {'Played': true});
      await ctx.run(ctx.of().refresh);
      await ctx.run(() => ctx.clientOf().userData.markPlayedItem(itemId: 's1e3'));
      expect([for (final title in ctx.of().watched) title.id], ['s1e2', 's1e3']);
      await ctx.run(() => ctx.of().removeTitles({for (final title in ctx.of().watched) title.id!}));
      expect(ctx.files, {'srv-s1e1.mkv'});
    });

    test('a song that was heard and a book that was read are nothing that was watched', () async {
      home
        ..addAlbum(2)
        ..add({'Id': 'book', 'Type': 'AudioBook'}, bytes: 100);
      await ctx.take('album', kind: DownloadKind.whole);
      await ctx.take('book');
      await ctx.time.pass(const Duration(hours: 1));
      for (final id in ['song1', 'book', 's1e2']) {
        await ctx.run(() => ctx.clientOf().userData.markPlayedItem(itemId: id));
      }
      expect([for (final title in ctx.of().watched) title.id], ['s1e2']);
      expect([for (final title in ctx.of().watchedSince) title.id], ['s1e2']);
    });

    test('those watched since they are here are known apart from what was known before', () async {
      final before = ctx.now().subtract(const Duration(days: 9)).toIso8601String();
      home.mark('s1e1', {'Played': true, 'LastPlayedDate': before});
      await ctx.time.pass(const Duration(hours: 1));
      home.mark('s1e2', {'Played': true, 'LastPlayedDate': ctx.now().toIso8601String()});
      await ctx.run(ctx.of().refresh);
      expect([for (final title in ctx.of().watched) title.id], ['s1e1', 's1e2']);
      expect([for (final title in ctx.of().watchedSince) title.id], ['s1e2']);
    });

    for (final (name, isAway) in [('', false), (' without the server', true)]) {
      test('one that was known before and is seen again to its middle$name is not watched yet', () async {
        home.mark('s1e1', {'Played': true, 'PlayCount': 1, 'LastPlayedDate': '2025-01-01T00:00:00.000Z'});
        await ctx.run(ctx.of().refresh);
        expect([for (final title in ctx.of().watched) title.id], ['s1e1']);

        home.isAway = isAway;
        final client = ctx.clientOf();
        await ctx.run(client.look);
        await ctx.time.pass(const Duration(hours: 1));
        Future<void> stop(Duration at) => ctx.run(
          () => client.session.reportPlaybackStopped(
            body: PlaybackStopInfo.of(itemId: 's1e1', positionTicks: at.inTicks),
          ),
        );
        await ctx.run(() => client.session.reportPlaybackStart(body: PlaybackStartInfo.of(itemId: 's1e1')));
        await stop(const Duration(minutes: 20));
        expect(ctx.of().find('s1e1')?.isPlayed, isTrue);
        expect(ctx.of().watched, isEmpty);
        expect(ctx.of().watchedSince, isEmpty);

        await stop(ctx.of().find('s1e1')!.runtime!);
        expect([for (final title in ctx.of().watchedSince) title.id], ['s1e1']);
      });
    }

    test('a film that is on its way stops it', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000)
        ..source.cutAfter = 300;
      await ctx.take('film');
      expect(ctx.folder.files.keys, contains('srv-film.mkv.1000.part'));
      await ctx.run(() => ctx.of().remove(wishOf('film')));
      expect(ctx.folder.files.keys.where((name) => name.contains('film')), isEmpty);
    });

    test('a film takes its other half along', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie', 'PartCount': 2}, bytes: 100)
        ..add({'Id': 'rest', 'Type': 'Movie', 'PartOf': 'film'}, bytes: 100);
      await ctx.take('film');
      await ctx.run(() => ctx.of().removeTitles({'film'}));
      expect(ctx.files.where((name) => !name.contains('s1e')), isEmpty);
    });
  });

  group('what was watched while the server was away', () {
    setUp(() async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      home.isAway = true;
      final client = ctx.clientOf();
      await ctx.run(client.look);
      await ctx.run(() => client.userData.markPlayedItem(itemId: 'film'));
      await ctx.run(ctx.of().removeAll);
      home.isAway = false;
    });

    test('is told although it was taken away before', () async {
      expect((ctx.downloads.hasUntold.value, ctx.of().isUntold('film')), (true, true));
      await ctx.run(ctx.of().refresh);
      expect(home.marks['ann/film'], containsPair('Played', true));
      expect((ctx.downloads.hasUntold.value, ctx.of().isUntold('film')), (false, false));
      expect(ctx.store.values.keys.where((key) => key.contains('watched')), isEmpty);

      home.requests.clear();
      await ctx.run(ctx.of().refresh);
      expect(home.requests, isEmpty);
    });

    test('is told after a restart as well', () async {
      await ctx.restart();
      expect(ctx.downloads.hasUntold.value, isTrue);
      await ctx.run(ctx.downloads.refresh);
      expect(home.marks['ann/film'], containsPair('Played', true));
    });

    test('waits for nobody whom the server has signed out', () async {
      await ctx.run(() => ctx.accounts.expire('ann'));
      expect(ctx.downloads.hasUntold.value, isFalse);
    });
  });

  group('a device that lets the app work for a moment only', () {
    /// Ends the app after 25 seconds, in which the server answers one question a second.
    Future<void> wake() async {
      await ctx.restart();
      var isOver = false;
      home.hold = (request) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (isOver) {
          await Completer<void>().future;
        }
      };
      unawaited(ctx.run(ctx.downloads.refresh));
      await ctx.time.pass(const Duration(seconds: 25));
      isOver = true;
    }

    Future<void> watch(String id, {String by = 'ann'}) =>
        ctx.run(() => ctx.of(by).note(id, (note) => note.mark(isPlayed: true, now: ctx.now()), isTold: false));

    test('goes on where it was with a long list of what was watched', () async {
      final ids = [for (var i = 0; i < 40; i++) 'film$i'];
      for (final id in ids) {
        home.add({'Id': id, 'Type': 'Movie'});
        await watch(id);
      }
      for (var wakes = 0; wakes < 6; wakes++) {
        await wake();
      }
      expect(home.marks.keys, {for (final id in ids) 'ann/$id'});
      expect(ctx.downloads.hasUntold.value, isFalse);
    });

    test('tells of everyone, although a server hangs', () async {
      await begin(people: ['ann', 'ben']);
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      await watch('film');
      await watch('film', by: 'ben');
      home.hold = (request) =>
          request.headers['Authorization']!.contains('Token="ann"') ? Completer<void>().future : null;
      unawaited(ctx.run(ctx.downloads.refresh));
      await ctx.time.pass(const Duration(seconds: 25));
      expect(home.marks['ben/film'], containsPair('Played', true));
    });

    test('tells of everyone before it asks for anything new', () async {
      await begin(people: ['ann', 'ben']);
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      await watch('film', by: 'ben');
      home.requests.clear();
      await ctx.run(ctx.downloads.refresh);
      expect(
        home.requests.map((request) => request.split('?').first),
        containsAllInOrder(['POST /UserItems/film/UserData', 'GET /Items']),
      );
    });

    test('asks a server that is away only once', () async {
      await watch('film');
      home
        ..requests.clear()
        ..isAway = true;
      await ctx.run(ctx.downloads.refresh);
      expect(home.requests, ['GET /GetUtcTime']);
      expect(ctx.downloads.hasUntold.value, isTrue);
    });
  });

  test('what was said of a title does not count any more when it is taken along again', () async {
    home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
    await ctx.take('film');
    await ctx.run(() => ctx.clientOf().userData.markPlayedItem(itemId: 'film'));
    await ctx.run(ctx.of().removeAll);
    await ctx.run(ctx.of().refresh);
    home.mark('film', {'Played': false});
    await ctx.take('film');
    expect(ctx.of().find('film')?.isPlayed, isFalse);
  });

  group('two people', () {
    setUp(() async {
      await begin(people: ['ann', 'ben']);
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
    });

    test('share a file, and it stays until neither wants it', () async {
      await ctx.take('film');
      await ctx.take('film', by: 'ben');
      expect(home.source.asked.where((entry) => entry.contains('Download')), hasLength(1));
      expect(ctx.of('ben').findFile('film'), isNotNull);

      await ctx.run(() => ctx.of().remove(wishOf('film')));
      expect(ctx.files, {'srv-film.mkv'});
      expect(ctx.of().findFile('film'), isNull);

      await ctx.run(() => ctx.of('ben').remove(wishOf('film', 'ben')));
      expect(ctx.folder.files, isEmpty);
    });

    test('do not see what the other has', () async {
      await ctx.take('film');
      expect(ctx.of('ben').wishes, isEmpty);
      expect(ctx.of('ben').find('film'), isNull);
      expect(ctx.of('ben').hasTitle('film'), isFalse);
    });

    test('who signs out takes theirs along', () async {
      home.add({'Id': 'hers', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      await ctx.take('hers');
      await ctx.take('film', by: 'ben');
      await ctx.run(() => ctx.accounts.remove(ctx.accounts.find('srv/ann')!));
      expect(ctx.folder.files.keys, {'wish-srv-ben-title-film.json', 'srv-film.mkv'});
    });

    test('who was removed while the app was ended takes theirs along as well', () async {
      await ctx.take('film');
      await AccountStore(ctx.store).remove(personOf('ann'));
      await ctx.restart();
      expect(ctx.folder.files, isEmpty);
    });

    test('whom the server has signed out keeps theirs, and gets the rest after signing in', () async {
      home.source.cutAfter = 50;
      await ctx.take('film');
      await ctx.run(() => ctx.accounts.expire('ann'));
      home.source.cutAfter = null;
      await ctx.time.pass(fetchFirstPause);
      expect(ctx.files, isEmpty);
      expect(ctx.of().wishes, hasLength(1));

      await ctx.run(() => ctx.accounts.signIn(personOf('ann', token: 'ann2'), address: homeAddress));
      expect(ctx.files, {'srv-film.mkv'});
    });

    test('on two servers have two files', () async {
      await ctx.accounts.signIn(personOf('ann', server: 'other'), address: Uri.parse('http://other'));
      await ctx.take('film');
      final other = ctx.downloads.of(ctx.accounts.find('other/ann')!);
      await ctx.run(() async => other.add(await other.look(BaseItemDto(home.items['film']!), DownloadKind.title)));
      expect(ctx.files, {'srv-film.mkv', 'other-film.mkv'});
    });
  });

  group('when the server has changed', () {
    test('a film with another file by now begins again', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000)
        ..source.cutAfter = 400;
      await ctx.take('film');
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 1200)
        ..addFile('/Items/film/Download', 1200, seed: 3)
        ..source.cutAfter = null;
      await ctx.time.pass(fetchFirstPause);
      await pumpEventQueue(times: 200);
      expect(ctx.file('srv-film.mkv'), bytesOf(1200, seed: 3));
      expect(ctx.folder.files.keys.where((name) => name.endsWith('.part')), isEmpty);
    });

    test('a file that was changed and that the server has not looked at yet waits', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000)
        ..addFile('/Items/film/Download', 1200);
      await ctx.take('film');
      expect(ctx.of().sumUp(wishOf('film')).problem, FetchProblem.changed);
      expect(ctx.of().sumUp(wishOf('film')).phase, FetchPhase.failed);
      expect(home.source.asked.where((entry) => entry.contains('Download')), hasLength(1));
    });

    test('a title that is gone before it was here says so, and one that is here stays', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
        ..add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      home.source.files.remove('/Items/other/Download');
      await ctx.take('other');
      expect(ctx.of().sumUp(wishOf('other')).problem, FetchProblem.gone);

      home.items.clear();
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {'srv-film.mkv'});
      expect(ctx.of().find('film'), isNotNull);
    });

    test('a film that was not there for a moment comes as soon as it is', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
        ..source.files.remove('/Items/film/Download');
      await ctx.take('film');
      expect(ctx.of().sumUp(wishOf('film')).problem, FetchProblem.gone);

      await ctx.run(ctx.of().refresh);
      expect(ctx.of().sumUp(wishOf('film')).problem, FetchProblem.gone);

      home.addFile('/Items/film/Download', 100);
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {'srv-film.mkv'});
    });

    test('a title that someone may not have any more goes', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
        ..add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      await ctx.take('other');
      home.items['film']!['CanDownload'] = false;
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {'srv-other.mkv'});
    });

    test('a title that is hidden from a child goes', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      home
        ..items.clear()
        ..policy = {'MaxParentalRating': 6};
      await ctx.run(ctx.of().refresh);
      expect(ctx.folder.files, isEmpty);
    });

    group('of someone who does not see every library', () {
      Map<String, Object?> only(List<String> folders) => {'EnableAllFolders': false, 'EnabledFolders': folders};

      setUp(() async {
        home
          ..addSeries(episodes: 3)
          ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100)
          ..policy = only(['films', 'shows']);
        await ctx.take('film');
        await ctx.take('season1', kind: DownloadKind.whole);
        await ctx.run(ctx.of().refresh);
        await ctx.restart();
        home.requests.clear();
      });

      test('titles go with their library', () async {
        home
          ..policy = only(['films'])
          ..hidden.addAll(['s1e1', 's1e2', 's1e3']);
        await ctx.run(ctx.of().refresh);
        expect(ctx.files, {'srv-film.mkv'});
        // One question for each library would do, but nobody knows which that is.
        expect(home.to('GET /UserItems'), hasLength(2));
      });

      test('a title that is gone stays, and nothing is asked twice', () async {
        home
          ..policy = only(['shows', 'films'])
          ..items.remove('film');
        await ctx.run(ctx.of().refresh);
        expect(ctx.files, contains('srv-film.mkv'));
        expect(home.to('GET /UserItems'), isEmpty);
      });
    });

    test('a title goes from someone who sees only some libraries by now', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      await ctx.run(ctx.of().refresh);
      home
        ..hidden.add('film')
        ..policy = {'EnableAllFolders': false};
      await ctx.run(ctx.of().refresh);
      expect(ctx.folder.files, isEmpty);
    });

    test('nothing goes because it cannot be asked', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.take('film');
      home.isAway = true;
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {'srv-film.mkv'});
      expect(ctx.logger.errors, isEmpty);
    });

    test('files come from its new address', () async {
      home
        ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 1000)
        ..source.cutAfter = 100;
      final orders = <List<FetchOrder>>[];
      ctx
        ..fetcher = _Recorder(orders)
        ..downloads = ctx.newDownloads();
      await ctx.open();
      await ctx.take('film');
      expect(orders.last.first.uri.host, 'home');
      await ctx.run(() async => ctx.accounts.addressesOf('srv')!.moveTo(Uri.parse('https://away.example')));
      expect(orders.last.first.uri.host, 'away.example');
    });
  });

  group('the next episodes', () {
    setUp(() async {
      home.addSeries(episodes: 6);
      await ctx.take('series', kind: DownloadKind.next);
    });

    test('are three, from where this person is', () async {
      expect(ctx.files, {'srv-s1e1.mkv', 'srv-s1e2.mkv', 'srv-s1e3.mkv'});
      expect(ctx.of().find('season1'), isNotNull);
    });

    test('move on with what was watched elsewhere, and keep what is here', () async {
      home
        ..mark('s1e1', {'Played': true})
        ..mark('s1e2', {'Played': true});
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {for (var episode = 1; episode <= 5; episode++) 'srv-s1e$episode.mkv'});
      expect([for (final title in ctx.of().watched) title.id], ['s1e1', 's1e2']);
    });

    test('move on as soon as one is watched here', () async {
      await ctx.run(() => ctx.clientOf().userData.markPlayedItem(itemId: 's1e1'));
      expect(ctx.files, contains('srv-s1e4.mkv'));
    });

    test('go over into the next season', () async {
      for (var episode = 1; episode <= 5; episode++) {
        home.mark('s1e$episode', {'Played': true});
      }
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, containsAll(['srv-s1e6.mkv', 'srv-s2e1.mkv', 'srv-s2e2.mkv']));
      expect(ctx.of().find('season2'), isNotNull);
    });

    test('that were taken away do not come back', () async {
      await ctx.run(() => ctx.of().removeTitles({'s1e2'}));
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {'srv-s1e1.mkv', 'srv-s1e3.mkv', 'srv-s1e4.mkv'});
      expect([for (final title in ctx.of().wishes.single.titles) title.id], ['s1e1', 's1e3', 's1e4']);
    });

    for (final (name, remove, left) in [
      ('all of them', (PersonDownloads person) => person.removeAll(), <String>[]),
      ('one of them', (PersonDownloads person) => person.removeTitles({'s1e2'}), ['s1e1', 's1e3', 's1e4']),
    ]) {
      test('stay away when someone takes away $name while the server is asked', () async {
        home.mark('s1e1', {'Played': true});
        final answer = Completer<void>();
        home.hold = (request) =>
            request.uri.path.contains('Items') && home.to('GET /Shows/NextUp').length > 1 ? answer.future : null;
        unawaited(ctx.run(ctx.of().refresh));
        await pumpEventQueue();
        await ctx.run(() => remove(ctx.of()));
        answer.complete();
        await ctx.run(() async {});
        expect([
          for (final wish in ctx.of().wishes)
            for (final title in wish.titles) title.id,
        ], left);
      });
    }

    test('that were seen elsewhere before they came need not come any more', () async {
      home.source.isAway = true;
      await ctx.run(ctx.of().removeAll);
      await ctx.take('series', kind: DownloadKind.next);
      home.mark('s1e1', {'Played': true});
      await ctx.run(ctx.of().refresh);
      expect([for (final title in ctx.of().wishes.single.titles) title.id], ['s1e2', 's1e3', 's1e4']);
    });

    test('are waited for when a series has no more', () async {
      for (final id in [...home.items.keys.where((id) => id.startsWith('s1e') || id.startsWith('s2e'))]) {
        home.mark(id, {'Played': true});
      }
      await ctx.run(ctx.of().refresh);
      await ctx.run(() => ctx.of().removeTitles({for (final title in ctx.of().titles) title.id!}));
      expect(ctx.files, isEmpty);
      expect(ctx.of().wishes, hasLength(1));

      home.add({
        'Id': 's2e7',
        'Type': 'Episode',
        'SeriesId': 'series',
        'SeasonId': 'season2',
        'ParentIndexNumber': 2,
        'IndexNumber': 7,
      }, bytes: 100);
      await ctx.run(ctx.of().refresh);
      expect(ctx.files, {'srv-s2e7.mkv'});
    });
  });

  test('music that is here can be shown and played in a car', () async {
    home
      ..addAlbum(2)
      ..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
    await ctx.take('film');
    await ctx.take('album', kind: DownloadKind.whole);
    expect([for (final item in await ctx.of().getTitles()) item.id], ['album']);
    expect([for (final item in await ctx.of().getSongs('album')) item.id], ['song1', 'song2']);
    expect(await ctx.of().getSongs('film'), isEmpty);
    expect(await ctx.of().getSongs('other'), isEmpty);
  });
}

/// Fetches nothing, and remembers what it was to fetch.
class _Recorder implements Fetcher {
  _Recorder(this.orders);

  final List<List<FetchOrder>> orders;
  final told = StreamController<FetchReport>.broadcast(sync: true);
  List<FetchReport> remembered = const [];

  @override
  Stream<FetchReport> get reports => told.stream;

  @override
  Future<List<FetchReport>> recall() async => remembered;

  @override
  Future<void> want(List<FetchOrder> wanted) async => orders.add(wanted);

  @override
  Future<void> retry({Set<String>? names}) async {}
}
