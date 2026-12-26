import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_home.dart';
import 'fake_pieces.dart';

const _small = Quality.upTo(100000);
const _hevc = Quality.custom(CustomQuality(codec: 'hevc'));

/// What somebody is about to take along, and what they are told of it before.
void main() {
  late DownloadsContext ctx;
  late FakeHome home;

  Map<String, Object?> fileOf(String id, {int bytes = 9000000, int? bitrate = 4000000}) => {
    'Id': id,
    'Protocol': 'File',
    'Container': 'mkv',
    'Size': bytes,
    'Bitrate': bitrate,
    'RunTimeTicks': 180000000,
    'MediaStreams': [
      {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': 1920, 'Height': 1080, 'ReferenceFrameRate': 25},
      for (var index = 1; index < 3; index++)
        {'Type': 'Audio', 'Index': index, 'Codec': 'aac', 'Channels': 2, 'BitRate': 8000},
    ],
    'DefaultAudioStreamIndex': 1,
  };

  void addFilm(String id, {List<Map<String, Object?>>? files}) {
    home.add({'Id': id, 'Type': 'Movie', 'RunTimeTicks': 180000000}, bytes: 1);
    home.items[id]!['MediaSources'] = files ?? [fileOf(id)];
  }

  setUp(() async {
    ctx = await DownloadsContext.start();
    home = ctx.home;
    home.source.film = FakeFilm(codec: 'avc1');
    ctx.capabilities = const PlaybackCapabilities(
      containers: ['mkv', 'mp4'],
      video: [
        VideoSupport(codec: 'h264'),
        VideoSupport(codec: 'hevc'),
      ],
      audioContainers: ['mp3', 'm4a'],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
    );
    addFilm('film');
    home.add({'Id': 'album', 'Type': 'MusicAlbum'});
    home.add({'Id': 'song', 'Type': 'Audio', 'AlbumId': 'album'}, bytes: 1000);
    home.add({'Id': 'book', 'Type': 'AudioBook'}, bytes: 1000);
    await ctx.open();
  });

  OfferDraft newDraft(
    List<String> ids, {
    Quality videos = Quality.best,
    Quality music = Quality.best,
    bool Function(BaseItemDto item)? canShrink,
    List<BaseItemDto> replacing = const [],
  }) => OfferDraft(
    here: ctx.of(),
    items: [for (final id in ids) BaseItemDto(home.items[id]!)],
    canShrink: canShrink ?? (item) => item.type != BaseItemKind.audioBook,
    logger: ctx.logger,
    videos: videos,
    music: music,
    replacing: replacing,
  );

  Future<OfferDraft> ask(List<String> ids, {Quality videos = Quality.best, Quality music = Quality.best}) async {
    final sut = newDraft(ids, videos: videos, music: music);
    await ctx.run(sut.ask);
    return sut;
  }

  Iterable<String> questions() => home.requests.where((request) => request.contains('PlaybackInfo'));

  test('knows nothing before it has asked', () {
    final sut = newDraft(['film']);
    expect((sut.offer, sut.canCome, sut.size, sut.isHereAlready), (null, false, 0, false));
  });

  group('another quality', () {
    test('has a size at once, and the one that the server says as soon as it has', () async {
      final sut = await ask(['film']);
      expect((sut.size, sut.isGuess), (9000000, false));

      final held = Completer<void>();
      home.hold = (request) => request.uri.path.endsWith('PlaybackInfo') ? held.future : null;
      final asking = ctx.run(() => sut.chooseQuality(OfferPart.videos, _small));
      await pumpEventQueue();
      expect((sut.isAsking, sut.canCome), (true, true));
      expect((sut.size, sut.isGuess), (100000 * 18 ~/ 8, true));
      expect(sut.listFacts(OfferPart.videos), isEmpty);

      held.complete();
      await asking;
      expect((sut.isAsking, sut.offer!.quality), (false, _small));
      expect(sut.size, inInclusiveRange(1000, 100000 * 18 ~/ 8));
      expect(sut.listFacts(OfferPart.videos).single.codec, 'h264');
    });

    test('is asked for once, whoever goes back and forth', () async {
      final sut = await ask(['film']);
      for (final quality in [_small, Quality.best, _small, Quality.best]) {
        await ctx.run(() => sut.chooseQuality(OfferPart.videos, quality));
      }
      expect(questions(), hasLength(1));
      expect((sut.size, sut.isGuess), (9000000, false));
    });

    test('that was chosen last counts, whatever comes last', () async {
      final sut = await ask(['film']);
      final held = Completer<void>();
      home.hold = (request) => request.uri.path.endsWith('PlaybackInfo') ? held.future : null;
      final first = ctx.run(() => sut.chooseQuality(OfferPart.videos, _small));
      home.hold = null;
      await ctx.run(() => sut.chooseQuality(OfferPart.videos, Quality.best));
      held.complete();
      await first;
      expect((sut.offer!.quality, sut.size), (Quality.best, 9000000));
    });

    test('about which the server says nothing leaves what is known, and can be asked for again', () async {
      final sut = await ask(['film']);
      home.isAway = true;
      await ctx.run(() => sut.chooseQuality(OfferPart.videos, _small));
      expect(sut.error, isA<ServerUnreachable>());
      expect((sut.offer?.quality, sut.canCome), (Quality.best, false));
      expect((sut.size, sut.isGuess, sut.listFacts(OfferPart.videos).length), (100000 * 18 ~/ 8, true, 0));

      home.isAway = false;
      await ctx.run(sut.ask);
      expect((sut.error, sut.offer?.quality, sut.canCome), (null, _small, true));
    });

    test('of music leaves videos as they are', () async {
      final sut = await ask(['film', 'song']);
      await ctx.run(() => sut.chooseQuality(OfferPart.music, const Quality.upTo(64000)));
      expect(questions().single, contains('/song/'));
      expect((sut.sizeOf(OfferPart.videos), sut.isGuessOf(OfferPart.videos)), (9000000, false));
      expect((sut.sizeOf(OfferPart.music), sut.isGuessOf(OfferPart.music)), (sut.size - 9000000, true));
      await ctx.run(sut.add);
      expect(
        [for (final wish in ctx.of().wishes) (wish.item.id, wish.quality)],
        [('film', Quality.best), ('song', const Quality.upTo(64000))],
      );
    });
  });

  group('there is to choose', () {
    test('what is less than the file, and a quality for each part', () async {
      final sut = await ask(['film', 'song', 'book']);
      expect(sut.parts, OfferPart.values);
      expect(sut.listQualitiesOf(OfferPart.videos), const [
        Quality.best,
        Quality.upTo(3000000),
        Quality.upTo(1500000),
        Quality.upTo(720000),
        Quality.upTo(420000),
      ]);
      // Nobody knows the bitrate of the song.
      expect(sut.listQualitiesOf(OfferPart.music), [Quality.best, ...musicQualitySteps.map(Quality.upTo)]);
      expect(sut.sizeIn(OfferPart.videos, const Quality.upTo(720000)), 720000 * 18 ~/ 8);
      expect(sut.sizeIn(OfferPart.videos, Quality.best), 9000000);
    });

    test('nothing of a book, and nothing for someone whom the server converts nothing for', () async {
      expect((await ask(['book'])).parts, isEmpty);
      expect(newDraft(['film', 'song'], canShrink: (item) => item.isMusic).parts, [OfferPart.music]);
    });

    test('the file as it is, where that is no more than what somebody wants', () async {
      const large = Quality.upTo(8000000);
      final sut = await ask(['film'], videos: large);
      expect((sut.markedIn(OfferPart.videos), sut.isGuess), (Quality.best, false));
      expect(sut.listQualitiesOf(OfferPart.videos), isNot(contains(large)));

      home.addSeries(episodes: 1, bytes: 5000);
      final next = await ask(['series'], videos: large);
      // It also holds for those that come later.
      expect(next.markedIn(OfferPart.videos), large);
      expect(next.listQualitiesOf(OfferPart.videos), contains(large));
    });
  });

  group('is told', () {
    test('that a codec is switched off', () async {
      home.switchedOff.add('hevc');
      final sut = await ask(['film'], videos: _hevc);
      expect(sut.gaps.single.gap, QualityGap.codecSwitchedOff);
      expect(sut.gaps.single.file.forecast?.facts?.codec, 'h264');
      expect(sut.isWorthAsking, isTrue);
    });

    test('nothing more than the size of a file that is less than they allow', () async {
      final sut = await ask(['film'], videos: const Quality.upTo(8000000));
      expect(sut.gaps, isEmpty);

      const more = Quality.custom(CustomQuality(codec: 'h264', most: 8000000));
      final custom = await ask(['film'], videos: more);
      expect(custom.gaps.map((gap) => gap.gap), [QualityGap.fileHasFewerBits]);
      expect(custom.gaps.single.file.forecast?.isAsItIs, isTrue);
      expect((await ask(['film', 'song'], videos: more)).gaps, isEmpty);
    });

    test('that there are fewer lines only when they have put a quality together', () async {
      home.add({'Id': 'large', 'Type': 'Movie', 'RunTimeTicks': 180000000}, bytes: 1);
      final file = fileOf('large');
      final video = (file['MediaStreams']! as List<Object?>).first! as Map<String, Object?>;
      home.items['large']!['MediaSources'] = [
        file
          ..['MediaStreams'] = [
            {...video, 'Width': 3840, 'Height': 2160},
          ],
      ];
      expect((await ask(['large'], videos: _small)).gaps, isEmpty);
      final custom = await ask(['large'], videos: const Quality.custom(CustomQuality(most: 100000)));
      expect(custom.gaps.single.gap, QualityGap.fewerLines);
    });
  });

  group('one tap is enough', () {
    test('for a film in the quality that somebody always wants', () async {
      final only = fileOf('film');
      (only['MediaStreams']! as List<Object?>).removeLast();
      addFilm('film', files: [only]);
      for (final quality in [Quality.best, _small]) {
        final sut = await ask(['film'], videos: quality);
        expect(sut.isWorthAsking, isFalse, reason: '$quality');
      }
    });

    test('but not for a copy that can have one of two sounds', () async {
      expect((await ask(['film'])).isWorthAsking, false);
      final sut = await ask(['film'], videos: _small);
      expect((sut.isWorthAsking, sut.audioIndex), (true, null));
      expect(sut.file?.sounds, [1, 2]);

      sut.chooseSound(2);
      await ctx.run(sut.add);
      expect(TitleCopy.of(ctx.of().wishes.single.titles.single.mediaSources.single)?.audioIndex, 2);

      // The file as it is has them all.
      await ctx.run(() => sut.chooseQuality(OfferPart.videos, Quality.best));
      expect(sut.audioIndex, isNull);
    });

    test('nor for someone whom the server makes nothing smaller', () async {
      home.policy = {'EnableVideoPlaybackTranscoding': false};
      final sut = await ask(['film'], videos: _small);
      expect((sut.gaps.single.gap, sut.isWorthAsking, sut.size), (QualityGap.notAllowed, true, 9000000));
      expect(sut.canCome, isTrue);
    });
  });

  group('the other qualities of a film', () {
    test('are asked about one after the other, and then have the size that the server says', () async {
      final sut = await ask(['film']);
      final steps = [...sut.listQualitiesOf(OfferPart.videos).skip(1)];
      expect([for (final step in steps) sut.forecastIn(step)], everyElement(isNull));

      await ctx.run(() => sut.askAhead(isWanted: () => true));
      expect(questions(), hasLength(steps.length));
      expect([for (final step in steps) sut.forecastIn(step)?.facts?.lines], everyElement(isNotNull));
      expect(
        [for (final step in steps) sut.sizeIn(OfferPart.videos, step)],
        [for (final step in steps) sut.forecastIn(step)?.size],
      );

      await ctx.run(() => sut.chooseQuality(OfferPart.videos, steps.last));
      expect(sut.size, sut.sizeIn(OfferPart.videos, steps.last));
      expect(questions(), hasLength(steps.length), reason: 'All of it was said before');
    });

    test('are left alone once nobody looks any more', () async {
      final sut = await ask(['film']);
      await ctx.run(() => sut.askAhead(isWanted: () => false));
      expect(questions(), hasLength(1));
    });

    test('stay guesses where the server says nothing', () async {
      final sut = await ask(['film']);
      home.isAway = true;
      await ctx.run(() => sut.askAhead(isWanted: () => true));
      expect((sut.error, sut.forecastIn(_small)), (null, null));
      expect(sut.sizeIn(OfferPart.videos, _small), 100000 * 18 ~/ 8);
    });

    test('are not asked about for several titles, nor for songs', () async {
      addFilm('other');
      for (final ids in [
        ['film', 'other'],
        ['song'],
      ]) {
        final sut = await ask(ids);
        await ctx.run(() => sut.askAhead(isWanted: () => true));
      }
      expect(questions(), isEmpty);
    });
  });

  group('whoever thinks about a quality of their own', () {
    test('hears what would come, and nothing changes until they take it', () async {
      final sut = await ask(['film', 'song']);
      final (:forecast, :file) = (await ctx.run(() => sut.foretell(_hevc))).single;
      expect((forecast.delivery, forecast.facts?.codec, file.id), (Delivery.converted, 'hevc', 'film'));
      expect((sut.qualityOf(OfferPart.videos), sut.size), (Quality.best, 9001000));

      final asked = questions().length;
      await ctx.run(() => sut.chooseQuality(OfferPart.videos, _hevc));
      expect(questions(), hasLength(asked));
      expect(sut.listFacts(OfferPart.videos).single.codec, 'hevc');
    });

    test('hears of several at once what is the same of all, and how large they are together', () async {
      addFilm('large', files: [fileOf('large', bytes: 18000000, bitrate: 8000000)]);
      final sut = await ask(['film', 'large']);
      Future<QualityForecast> foretell(Quality quality) async =>
          QualityForecast.sumUp(await ctx.run(() => sut.foretell(quality)));
      final forecast = await foretell(const Quality.upTo(4000000));
      expect((forecast.delivery, forecast.facts?.codec, forecast.facts?.bitrate), (Delivery.converted, 'h264', null));
      expect(forecast.size, inInclusiveRange(9000001, 18000000));

      final asTheyAre = await foretell(Quality.best);
      expect((asTheyAre.delivery, asTheyAre.size), (Delivery.original, 27000000));
    });

    test('hears of each of several why something else comes', () async {
      home.switchedOff.add('hevc');
      final own = fileOf('own');
      (own['MediaStreams']! as List<Map<String, Object?>>).first['Codec'] = 'hevc';
      addFilm('own', files: [own]);
      final sut = await ask(['own', 'film']);
      final all = await ctx.run(() => sut.foretell(_hevc));
      expect(
        [for (final (:forecast, :file) in all) (file.id, forecast.facts?.codec, forecast.gaps.singleOrNull)],
        [('own', 'hevc', null), ('film', 'h264', QualityGap.codecSwitchedOff)],
      );
    });

    test('hears it only where not too many would have to be asked about', () async {
      final ids = [for (var i = 0; i <= mostForetold; i++) 'film$i'];
      ids.forEach(addFilm);
      expect((await ask([...ids.skip(1), 'song'])).canForetell, isTrue);
      expect((await ask(ids)).canForetell, isFalse);
    });

    test('hears nothing of songs', () async {
      final sut = await ask(['album']);
      expect(await ctx.run(() => sut.foretell(_hevc)), isEmpty);
      expect(sut.forecastIn(_hevc), isNull);
    });

    test('is told again after the server could not be asked', () async {
      final sut = await ask(['film']);
      home.isAway = true;
      await expectLater(ctx.run(() => sut.foretell(_hevc)), throwsA(isA<ServerUnreachable>()));
      home.isAway = false;
      expect((await ctx.run(() => sut.foretell(_hevc))).single.forecast.facts?.codec, 'hevc');
    });

    test('knows which codecs are switched off, with one look', () async {
      home.switchedOff.add('hevc');
      final sut = await ask(['film']);
      expect(sut.codecs, ['h264', 'hevc']);
      home.isAway = true;
      await expectLater(ctx.run(sut.findSwitchedOff), throwsA(isA<ServerUnreachable>()));
      home.isAway = false;
      expect(await ctx.run(sut.findSwitchedOff), {'hevc'});
      final asked = questions().length;
      expect(await ctx.run(sut.findSwitchedOff), {'hevc'});
      expect(questions(), hasLength(asked));
      expect(await ctx.run((await ask(['album'])).findSwitchedOff), isEmpty);
    });
  });

  test('a version that was chosen stays in any quality', () async {
    addFilm('film', files: [fileOf('film'), fileOf('large', bytes: 18000000, bitrate: 8000000)]);
    home.addFile('/Items/large/Download', 18000000);
    final sut = await ask(['film']);
    expect((sut.size, sut.isWorthAsking), (9000000, true));

    sut.chooseVersion(sut.files.last);
    expect((sut.size, sut.file?.source.id), (18000000, 'large'));
    expect(sut.listQualitiesOf(OfferPart.videos), contains(const Quality.upTo(6000000)));

    await ctx.run(() => sut.chooseQuality(OfferPart.videos, _small));
    expect(sut.file?.source.id, 'large');
    await ctx.run(sut.add);
    expect(ctx.of().wishes.single.titles.single.mediaSources.single.id, 'large');
  });

  test('what comes in the place of a copy begins with its version, and leaves the wish of that', () async {
    addFilm('film', files: [fileOf('film'), fileOf('large', bytes: 18000000, bitrate: 8000000)]);
    home.add({'Id': 'list', 'Type': 'Playlist'});
    home.playlists['list'] = ['film'];
    final offer = await ctx.run(
      () => ctx.of().look(BaseItemDto(home.items['list']!), DownloadKind.whole, quality: _small),
    );
    await ctx.run(() => ctx.of().add(offer, file: offer.titles.single.files.last.source));
    final [copy] = ctx.of().wishes.single.titles;

    final sut = newDraft(['film'], replacing: [copy]);
    await ctx.run(sut.ask);
    expect((sut.file?.source.id, sut.size, sut.canCome), ('large', 18000000, true));
    await ctx.run(sut.add);
    final DownloadWish(:item, titles: [title]) = ctx.of().wishes.single;
    expect((item.id, title.mediaSources.single.id), ('list', 'large'));
    expect(TitleCopy.of(title.mediaSources.single), isNull);
  });

  test('what is here in the same quality need not come again, and in another one it does', () async {
    home.addFile('/Items/film/Download', 9000000);
    await ctx.take('film');
    await pumpEventQueue(times: 600);
    final sut = await ask(['film']);
    expect((sut.isHereAlready, sut.canCome, sut.size), (true, false, 0));

    await ctx.run(() => sut.chooseQuality(OfferPart.videos, _small));
    expect((sut.isHereAlready, sut.canCome), (false, true));
    expect(sut.size, greaterThan(0));
  });

  test('is over with an error when there is no room to write it down', () async {
    final sut = await ask(['film']);
    ctx.folder.failure = const NoRoomLeft();
    await expectLater(ctx.run(sut.add), throwsA(isA<NoRoomLeft>()));
  });
}
