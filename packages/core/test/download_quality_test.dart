import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_home.dart';
import 'fake_pieces.dart';

const _small = Quality.upTo(100000);
const _av1 = Quality.custom(CustomQuality(codec: 'av1', lines: 720, most: 200000));

/// Titles that somebody wants smaller than they are, or in a codec of their choice.
void main() {
  late DownloadsContext ctx;
  late FakeHome home;

  Map<String, Object?> fileOf(String id, {required int bytes, int bitrate = 400000}) => {
    'Id': id,
    'Protocol': 'File',
    'Container': 'mkv',
    'Size': bytes,
    'Bitrate': bitrate,
    'RunTimeTicks': 180000000,
    'MediaStreams': [
      {
        'Type': 'Video',
        'Index': 0,
        'Codec': 'h264',
        'Width': 1920,
        'Height': 1080,
        'BitRate': bitrate - 8000,
        'ReferenceFrameRate': 25,
      },
      {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Channels': 2, 'BitRate': 8000, 'Language': 'eng'},
      {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'Channels': 2, 'BitRate': 8000, 'Language': 'deu'},
    ],
    'DefaultAudioStreamIndex': 1,
  };

  void addFilm({String id = 'film', int bytes = 900000, int bitrate = 400000}) {
    home.add({'Id': id, 'Type': 'Movie', 'RunTimeTicks': 180000000}, bytes: bytes);
    home.items[id]!['MediaSources'] = [fileOf(id, bytes: bytes, bitrate: bitrate)];
    home.addFile('/Items/$id/File', bytes);
  }

  void addEpisodes(int count) {
    home.addSeries(episodes: count, bytes: 5000);
    for (final MapEntry(key: id, value: item) in home.items.entries) {
      if (item['Type'] == 'Episode') {
        item['MediaSources'] = [fileOf(id, bytes: 5000)];
        home.addFile('/Items/$id/File', 5000);
      }
    }
  }

  setUp(() async {
    ctx = await DownloadsContext.start(people: ['ann', 'ben']);
    home = ctx.home;
    home.source.film = FakeFilm(codec: 'avc1');
    ctx.capabilities = const PlaybackCapabilities(
      containers: ['mkv', 'mp4'],
      video: [
        VideoSupport(codec: 'h264'),
        VideoSupport(codec: 'hevc'),
        VideoSupport(codec: 'av1'),
      ],
      audioContainers: ['mp3', 'm4a'],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
    );
    addFilm();
    await ctx.open();
  });

  Future<DownloadOffer> look(String id, Quality quality, {DownloadKind kind = DownloadKind.title}) =>
      ctx.run(() => ctx.of().look(BaseItemDto(home.items[id]!), kind, quality: quality));

  Future<QualityForecast?> foresee(Quality quality) async =>
      chooseFile((await look('film', quality)).titles.single.files)?.forecast;

  Future<void> settle() => pumpEventQueue(times: 600);

  Iterable<String> questions() => home.requests.where((request) => request.contains('PlaybackInfo'));

  TitleCopy? copyOf(String id, {String by = 'ann'}) => switch (ctx.of(by).findFile(id)) {
    (:final source, uri: _) => TitleCopy.of(source),
    null => null,
  };

  /// Under which name the file is here that plays.
  String? playing(String id, {String by = 'ann'}) => ctx.of(by).findFile(id)?.uri.pathSegments.last;

  group('a film that somebody wants smaller', () {
    test('comes as a copy with no more bits than they allow, and says so before', () async {
      final offer = await look('film', _small);
      expect(offer.titles.single.files.single.forecast?.delivery, Delivery.converted);
      expect(offer.titles.single.files.single.forecast?.facts?.codec, 'h264');
      expect(offer.size, lessThan(900000 ~/ 3));
      expect(offer.gaps, isEmpty);
      expect((offer.copyCount, offer.quality), (1, _small));
      expect(home.source.asked, isEmpty);

      await ctx.run(() => ctx.of().add(offer));
      await settle();
      expect(ctx.files, {matches(r'^srv-film-[0-9a-f]+\.mp4$')});
      expect(copyOf('film')?.quality, _small);
      expect(ctx.of().wishes.single.quality, _small);
      expect(home.source.asked.where((path) => path.contains('Download')), isEmpty);
    });

    test('comes as it is where it is no more than that, and nobody is asked', () async {
      expect((await foresee(const Quality.upTo(400000)))?.isAsItIs, isTrue);
      await ctx.take('film', quality: const Quality.upTo(400000));
      await settle();
      expect(ctx.files, {'srv-film.mkv'});
      expect(questions(), isEmpty);
    });

    test('comes as it is where the server makes nothing of it for them, and says why', () async {
      home.policy = {'EnableVideoPlaybackTranscoding': false};
      final forecast = await foresee(_small);
      expect((forecast?.isAsItIs, forecast?.size), (true, 900000));
      expect(forecast?.gaps, {QualityGap.notAllowed});

      await ctx.take('film', quality: _small);
      await settle();
      expect(ctx.files, {'srv-film.mkv'});
      expect((await look('film', _small)).titles.single.isHere, isTrue);
    });

    test('comes as it is where this device plays no copies', () async {
      ctx.capabilities = const PlaybackCapabilities(
        containers: ['mkv'],
        video: [VideoSupport(codec: 'h264')],
        audioCodecs: ['aac'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264'],
        segmentAudioCodecs: ['aac'],
      );
      expect((await foresee(_small))?.gaps, {QualityGap.impossible});
      expect(ctx.of().listCodecs(), isEmpty);
    });

    test('has the sound that somebody chose', () async {
      final offer = await look('film', _small);
      expect(offer.titles.single.files.single.sounds, [1, 2]);
      await ctx.run(() => ctx.of().add(offer, audioIndex: 2));
      await settle();
      expect((copyOf('film')?.audioIndex, copyOf('film')?.quality), (2, _small));
    });

    test('is one that is small already where there are several', () async {
      home.items['film']!['MediaSources'] = [
        fileOf('film', bytes: 900000),
        fileOf('light', bytes: 1000, bitrate: 90000),
      ];
      home.addFile('/Items/light/Download', 1000);
      await ctx.take('film', quality: _small);
      await settle();
      expect(ctx.files, {'srv-light.mkv'});
    });
  });

  group('a quality of their own', () {
    test('is asked for with its codec first, and with no more lines', () async {
      home.source.film = FakeFilm(codec: 'av01', sides: (1280, 720));
      expect(ctx.of().listCodecs(), ['h264', 'hevc', 'av1']);
      final forecast = await foresee(_av1);
      expect((forecast?.facts?.codec, forecast?.facts?.width, forecast?.facts?.height), ('av1', 1280, 720));
      expect(forecast?.gaps, isEmpty);

      await ctx.take('film', quality: _av1);
      await settle();
      final copy = copyOf('film')!;
      expect(copy.recipe, contains('VideoCodec=av1,h264,hevc'));
      expect(copy.recipe, contains('AllowVideoStreamCopy=false'));
      expect(copy.recipe, contains('MaxWidth=1280&MaxHeight=720'));
      expect((copy.made?.codec, copy.made?.width, copy.isAsPromised), ('av1', 1280, true));
    });

    test('says which codec comes where the owner of the server has switched that one off', () async {
      home.switchedOff.add('av1');
      final forecast = await foresee(_av1);
      expect(forecast?.facts?.codec, 'h264');
      expect(forecast?.gaps, {QualityGap.codecSwitchedOff});
    });

    test('says which codec comes where this device does not play that one', () async {
      ctx.capabilities = const PlaybackCapabilities(
        containers: ['mkv', 'mp4'],
        video: [VideoSupport(codec: 'h264')],
        audioCodecs: ['aac'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264'],
        segmentAudioCodecs: ['aac'],
      );
      final forecast = await foresee(_av1);
      expect(forecast?.facts?.codec, 'h264');
      expect(forecast?.gaps, {QualityGap.codecNotPlayed});
    });

    test('is a file that is all of that already', () async {
      expect((await foresee(const Quality.custom(CustomQuality(codec: 'h264', lines: 1080))))?.isAsItIs, isTrue);
      expect(questions(), isEmpty);
    });
  });

  group('what really came', () {
    test('is known after the first piece, and how many bits that is once all of it is here', () async {
      home.source.breakAt = (piece: 1, after: 0);
      await ctx.take('film', quality: _small);
      await settle();
      TitleCopy coming() => TitleCopy.of(ctx.of().wishes.single.titles.single.mediaSources.single)!;
      expect(coming().made, const StreamFacts(codec: 'h264', width: 1920, height: 1080));

      home.source.breakAt = null;
      await ctx.run(ctx.downloads.retry);
      await settle();
      final bitrate = copyOf('film')!.made!.bitrate!;
      expect(bitrate, inInclusiveRange(1, ctx.file(ctx.files.single)!.length * 8 / 18));
      await ctx.restart();
      expect(copyOf('film')?.made?.bitrate, bitrate);
    });

    test('has the bits that play, and not what a break has left in the file', () async {
      Future<(int?, int)> take({required bool isBroken}) async {
        home.source.breakAt = isBroken ? (piece: 2, after: 900) : null;
        await ctx.take('film', quality: _small);
        await settle();
        home.source.breakAt = null;
        await ctx.run(ctx.downloads.retry);
        await settle();
        final taken = (copyOf('film')?.made?.bitrate, ctx.file(ctx.files.single)!.length);
        await ctx.run(ctx.of().removeAll);
        return taken;
      }

      final (whole, broken) = (await take(isBroken: false), await take(isBroken: true));
      expect(broken.$1, whole.$1);
      expect(broken.$2, greaterThan(whole.$2));
    });

    test('is not what was promised where the server makes something else by then', () async {
      home.source.film = FakeFilm(codec: 'hvc1');
      await ctx.take('film', quality: _small);
      await settle();
      final copy = copyOf('film')!;
      expect((copy.promised?.codec, copy.made?.codec, copy.isAsPromised), ('h264', 'hevc', false));
      expect(findFacts(ctx.of().findFile('film')!.source)?.codec, 'hevc');
    });
  });

  group('taken again in another quality', () {
    test('a film plays as it was until the other one is here, also after a restart', () async {
      await ctx.take('film');
      await settle();
      home.source.breakAt = (piece: 2, after: 100);
      await ctx.take('film', quality: _small);
      await settle();
      expect(ctx.of().wishes, hasLength(1));
      expect(playing('film'), 'srv-film.mkv');
      expect(ctx.of().sumUp(ctx.of().wishes.single).phase, isNot(FetchPhase.done));
      expect(groupTitles(ctx.of()).single.titles.single.id, 'film');

      await ctx.restart();
      await settle();
      expect(playing('film'), 'srv-film.mkv');

      home.source.breakAt = null;
      await ctx.run(ctx.downloads.retry);
      await settle();
      expect(playing('film'), endsWith('.mp4'));
      expect(ctx.files, hasLength(1));
      expect(ctx.of().wishes.single.replaced, isEmpty);
      expect(ctx.of().sumUp(ctx.of().wishes.single).phase, FetchPhase.done);
    });

    test('the file itself comes in the place of a small one', () async {
      await ctx.take('film', quality: _small);
      await settle();
      expect((await look('film', Quality.best)).titles.single.isHere, isFalse);
      await ctx.take('film');
      await settle();
      expect(ctx.files, {'srv-film.mkv'});
    });

    test('one that is still here does not come again', () async {
      await ctx.take('film');
      await settle();
      home.source.breakAt = (piece: 2, after: 100);
      await ctx.take('film', quality: _small);
      await settle();
      await ctx.take('film');
      await settle();
      expect(playing('film'), 'srv-film.mkv');
      expect(ctx.of().wishes.single.replaced, isEmpty);
      expect(ctx.folder.files.keys.where((name) => name.endsWith(unfinishedEnding)), isEmpty);
      expect(home.source.asked.where((path) => path.contains('Download')), hasLength(1));
    });

    test('both go when somebody takes it away in between', () async {
      await ctx.take('film');
      await settle();
      home.source.breakAt = (piece: 2, after: 100);
      await ctx.take('film', quality: _small);
      await settle();
      await ctx.run(() => ctx.of().removeTitles({'film'}));
      expect(ctx.folder.files.keys, isEmpty);
    });

    test('a season plays from here all the time, in its order', () async {
      addEpisodes(3);
      await ctx.take('season1', kind: DownloadKind.whole);
      await settle();
      home.source.breakAt = (piece: 2, after: 100);
      await ctx.take('season1', kind: DownloadKind.whole, quality: _small);
      await settle();
      List<String?> here() => [for (final title in ctx.of().listHere(ctx.of().wishes.single)) title.id];
      expect(here(), ['s1e1', 's1e2', 's1e3']);

      home.source.breakAt = null;
      await ctx.run(ctx.downloads.retry);
      await settle();
      expect(here(), ['s1e1', 's1e2', 's1e3']);
      expect(ctx.files, everyElement(endsWith('.mp4')));
      expect(ctx.files, hasLength(3));
    });
  });

  group('two people', () {
    test('have a file each in two qualities, and one in the same', () async {
      await ctx.take('film');
      await ctx.take('film', by: 'ben', quality: _small);
      await settle();
      expect(ctx.files, hasLength(2));
      expect(playing('film'), 'srv-film.mkv');
      expect(playing('film', by: 'ben'), endsWith('.mp4'));

      await ctx.take('film', quality: _small);
      await settle();
      expect(ctx.files, hasLength(1));
      expect(copyOf('film')?.made?.bitrate, copyOf('film', by: 'ben')!.made!.bitrate);
    });
  });

  group('the file itself, in the place of a copy', () {
    Future<void> replace(Set<String> ids, {bool? mayCost}) async {
      final copies = [for (final wish in ctx.of().wishes) ...wish.titles.where((title) => ids.contains(title.id))];
      final offers = await ctx.run(() => ctx.of().lookAll(copies));
      await ctx.run(() => ctx.of().replace(copies, offers, mayCost: mayCost));
      await settle();
    }

    List<(String?, Quality)> titles() => [
      for (final title in ctx.of().wishes.single.titles) (title.id, TitleCopy.qualityOf(title.mediaSources.single)),
    ];

    test('leaves the others of a playlist as they are, and those away that were taken away', () async {
      addEpisodes(3);
      home.add({'Id': 'list', 'Type': 'Playlist'});
      home.playlists['list'] = ['s1e1', 's1e2', 's1e3'];
      await ctx.take('list', kind: DownloadKind.whole, quality: _small);
      await settle();
      await ctx.run(() => ctx.of().removeTitles({'s1e3'}));

      await replace({'s1e1'});
      expect(titles(), [('s1e1', Quality.best), ('s1e2', _small)]);
      expect((ctx.of().wishes.single.item.id, ctx.of().wishes.single.quality), ('list', _small));
      expect(playing('s1e1'), 'srv-s1e1.mkv');
      expect(ctx.files, hasLength(2));

      await replace({'s1e2'});
      expect(titles(), [('s1e1', Quality.best), ('s1e2', Quality.best)]);
      expect(ctx.of().wishes.single.quality, Quality.best);
    });

    test('is wanted for as long as it is on its way, while the copy plays', () async {
      addEpisodes(5);
      await ctx.take('series', kind: DownloadKind.next, quality: _small);
      await settle();
      home.source.isAway = true;
      await replace({'s1e1', 's1e2', 's1e3'});
      await ctx.run(ctx.of().refresh);
      await settle();
      expect(titles(), [for (var i = 1; i <= 3; i++) ('s1e$i', Quality.best)]);
      expect(playing('s1e1'), endsWith('.mp4'));

      home.source.isAway = false;
      home.mark('s1e1', {'Played': true});
      await ctx.run(ctx.of().refresh);
      await ctx.run(ctx.downloads.retry);
      await settle();
      expect(playing('s1e2'), 'srv-s1e2.mkv');
      expect(titles().last, ('s1e4', _small));
      expect(ctx.of().wishes.single.replaced, isEmpty);
    });

    test('is that of the same version', () async {
      home.items['film']!['MediaSources'] = [
        for (final id in ['film', 'other']) fileOf(id, bytes: 900000),
      ];
      home
        ..addFile('/Items/other/Download', 900000)
        ..add({'Id': 'other', 'Type': 'Movie'});
      final offer = await look('film', _small);
      final [_, other] = offer.titles.single.files;
      await ctx.run(() => ctx.of().add(offer, file: other.source));
      await settle();
      expect(copyOf('film')?.quality, _small);

      await replace({'film'});
      expect(playing('film'), 'srv-other.mkv');
      expect(ctx.of().wishes.single.quality, Quality.best);
    });

    test('comes at once, also of what somebody has wait, over any network where they say so', () async {
      home.source.isAway = true;
      await ctx.take('film', quality: _small);
      await ctx.run(() => ctx.of().pause(ctx.of().wishes.single, isPaused: true));
      await replace({'film'}, mayCost: true);
      final DownloadWish(:isPaused, :mayCost, :replaced) = ctx.of().wishes.single;
      expect((isPaused, mayCost, replaced.length), (false, true, 0));
    });

    test('does not come where the server has none any more', () async {
      await ctx.take('film', quality: _small);
      await settle();
      home.items.remove('film');
      await replace({'film'});
      expect(titles(), [('film', _small)]);
      expect(copyOf('film'), isNotNull);
    });
  });

  group('the next episodes', () {
    test('keep the quality of the first ones', () async {
      addEpisodes(5);
      await ctx.take('series', kind: DownloadKind.next, quality: _small);
      await settle();
      expect(ctx.files, hasLength(3));

      home.mark('s1e1', {'Played': true});
      await ctx.run(ctx.of().refresh);
      await settle();
      expect(copyOf('s1e4')?.quality, _small);
      expect(ctx.files, everyElement(endsWith('.mp4')));
    });

    test('that were seen before they are here in another quality stay as they are', () async {
      addEpisodes(5);
      await ctx.take('series', kind: DownloadKind.next);
      await settle();
      home.source.breakAt = (piece: 2, after: 100);
      await ctx.take('series', kind: DownloadKind.next, quality: _small);
      await settle();
      home.mark('s1e1', {'Played': true});
      await ctx.run(ctx.of().refresh);
      await settle();
      expect(playing('s1e1'), 'srv-s1e1.mkv');
    });

    test(
      'are those of the quality that somebody chose while the server was asked for more in the one before',
      () async {
        const smaller = Quality.upTo(50000);
        addEpisodes(5);
        await ctx.take('series', kind: DownloadKind.next, quality: _small);
        await settle();
        home.mark('s1e1', {'Played': true});
        final answer = Completer<void>();
        var asked = 0;
        home.hold = (request) => request.uri.path == '/Items/s1e4/PlaybackInfo' && asked++ == 0 ? answer.future : null;
        final refreshing = ctx.run(ctx.of().refresh);
        await settle();
        expect(asked, 1);

        await ctx.time.pass(const Duration(seconds: 1));
        await ctx.take('series', kind: DownloadKind.next, quality: smaller);
        answer.complete();
        await refreshing;
        await settle();

        final wish = ctx.of().wishes.single;
        expect(wish.titles.map((title) => title.id), ['s1e2', 's1e3', 's1e4']);
        expect(wish.titles.map((title) => TitleCopy.of(title.mediaSources.first)?.quality), everyElement(smaller));
      },
    );
  });

  group('music', () {
    void addSongs() {
      home.addAlbum(2);
      for (final id in ['song1', 'song2']) {
        home.items[id]!['RunTimeTicks'] = 180000000;
        home.items[id]!['MediaSources'] = [
          {
            'Id': id,
            'Protocol': 'File',
            'Container': 'mp3',
            'Size': 100,
            'Bitrate': 320000,
            'RunTimeTicks': 180000000,
            'MediaStreams': [
              {'Type': 'Audio', 'Index': 0, 'Codec': 'aac', 'Channels': 2, 'BitRate': 320000},
            ],
          },
        ];
        home.addFile('/Items/$id/File', 100);
      }
      home.source.film = FakeFilm(isSong: true);
    }

    test('comes with no more bits than somebody allows, and is heard meanwhile', () async {
      addSongs();
      await ctx.take('album', kind: DownloadKind.whole);
      await settle();
      home.source.breakAt = (piece: 1, after: 0);
      await ctx.take('album', kind: DownloadKind.whole, quality: const Quality.upTo(128000));
      await settle();
      expect([for (final song in await ctx.of().getSongs('album')) song.id], ['song1', 'song2']);
      expect(await ctx.of().getTitles(), hasLength(1));

      home.source.breakAt = null;
      await ctx.run(ctx.downloads.retry);
      await settle();
      expect(copyOf('song1')?.quality, const Quality.upTo(128000));
      expect(home.lists, isEmpty);
      expect(ctx.folder.files.keys.where((name) => name.endsWith('.mp3')), isEmpty);
    });

    test('has no quality that somebody put together', () async {
      addSongs();
      await ctx.take('album', kind: DownloadKind.whole, quality: _av1);
      await settle();
      expect(ctx.files, {'srv-song1.mp3', 'srv-song2.mp3'});
      expect(questions(), isEmpty);
    });

    test('is not made smaller for someone for whom the server converts no sound', () async {
      addSongs();
      home.policy = {'EnableAudioPlaybackTranscoding': false};
      final offer = await look('song1', const Quality.upTo(128000));
      expect(offer.gaps, {QualityGap.notAllowed});
    });
  });

  group('an offer', () {
    test('is made in another quality without asking what there is again', () async {
      addEpisodes(2);
      final offer = await look('season1', Quality.best, kind: DownloadKind.whole);
      home.requests.clear();
      final other = await ctx.run(() => ctx.of().lookAgain(offer, quality: _small));
      expect((other.copyCount, other.quality, other.holder?.id), (2, _small, 'season1'));
      expect(home.requests.where((request) => !request.contains('PlaybackInfo')), ['GET /Users/Me']);
    });

    test('of several things has a quality for each', () async {
      addEpisodes(1);
      final offers = await ctx.run(
        () => ctx.of().lookAll([
          BaseItemDto(home.items['film']!),
          BaseItemDto(home.items['season1']!),
        ], findQuality: (item) => item.id == 'film' ? _small : Quality.best),
      );
      expect([for (final offer in offers) (offer.quality, offer.copyCount)], [(_small, 1), (Quality.best, 0)]);
    });

    test('says about how large it is with so many bits', () async {
      final offer = await look('film', Quality.best);
      expect((offer.sizeUpTo(100000), offer.sizeUpTo(10000000)), (100000 * 18 ~/ 8, 864000));
      expect(offer.sizeUpTo(null), 900000);
      // A server that has made a good picture stops there.
      const film = {'Type': 'Video', 'Codec': 'h264', 'Width': 1920, 'Height': 1080, 'ReferenceFrameRate': 24};
      MediaSourceInfo newFile(Map<String, Object?> video) => MediaSourceInfo({
        'Size': 9000000000,
        'RunTimeTicks': 72000000000,
        'MediaStreams': [video],
      });
      expect(offer.sizeUpTo(8000000, file: newFile(film)), 4478976000);
      expect(offer.sizeUpTo(8000000, file: newFile({...film, 'ReferenceFrameRate': null})), 7200000000);
      // Of a file without a length nobody can say less than that it is no larger.
      final other = MediaSourceInfo.of(size: 5000, runTimeTicks: 0);
      expect((offer.sizeUpTo(null, file: other), offer.sizeUpTo(1000, file: other)), (5000, 5000));
    });
  });

  test('what is here or coming has the quality it was taken in, by itself or with its season', () async {
    addEpisodes(1);
    final [film, season, episode] = [
      for (final id in ['film', 'season1', 's1e1']) BaseItemDto(home.items[id]!),
    ];
    expect(ctx.of().qualityOf(film), isNull);
    await ctx.take('film');
    await ctx.take('season1', kind: DownloadKind.whole, quality: _small);
    expect([film, season, episode].map(ctx.of().qualityOf), [Quality.best, _small, _small]);
  });

  test('what comes as it is is written down as ever', () async {
    await ctx.take('film');
    final wish = ctx.readWish('wish-')['wish']! as Map<String, Object?>;
    expect(wish.keys, ['kind', 'titles', 'addedAt', 'parents', 'refused', 'isPaused']);
    expect(DownloadWish.fromJson(wish).quality, Quality.best);
  });

  test('a file that is too large by now is made smaller', () async {
    addFilm(bitrate: 90000);
    ctx.home.source.isAway = true;
    await ctx.take('film', quality: _small);
    addFilm(bytes: 900001);
    ctx.home.source.isAway = false;
    await ctx.run(ctx.of().refresh);
    await ctx.run(ctx.downloads.retry);
    await settle();
    expect(copyOf('film')?.quality, _small);
    expect(ctx.files, hasLength(1));
  });
}
