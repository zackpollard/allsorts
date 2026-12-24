import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_home.dart';
import 'fake_pieces.dart';

/// Titles that do not play on this device, of which the server makes copies.
void main() {
  late DownloadsContext ctx;
  late FakeHome home;

  Future<void> begin({List<String> people = const ['ann']}) async {
    ctx = await DownloadsContext.start(people: people);
    home = ctx.home;
    await ctx.open();
  }

  void addFilm({String id = 'film', int bytes = 90000, int seed = 1}) {
    home.add({'Id': id, 'Type': 'Movie', 'RunTimeTicks': 180000000});
    home.items[id]!['MediaSources'] = [wmvOf(id, bytes)];
    home.addFile('/Items/$id/File', bytes);
    home.source.film = FakeFilm(seed: seed);
  }

  Map<String, Object?> withWordsBeside(Map<String, Object?> file) => {
    ...file,
    'MediaStreams': [
      {'Type': 'Subtitle', 'Codec': 'srt', 'Index': 0, 'IsExternal': true, 'Path': '/film.srt'},
      for (final (index, stream) in (file['MediaStreams']! as List<Map<String, Object?>>).indexed)
        {...stream, 'Index': index + 1},
    ],
    'DefaultAudioStreamIndex': 2,
  };

  setUp(() async {
    await begin();
    addFilm();
  });

  Future<DownloadOffer> look(String id, {DownloadKind kind = DownloadKind.title, String by = 'ann'}) =>
      ctx.run(() => ctx.of(by).look(BaseItemDto(home.items[id]!), kind));

  Iterable<String> questions() => home.requests.where((request) => request.contains('PlaybackInfo'));

  void expectCopies(int count) {
    expect(ctx.files, hasLength(count));
    for (final name in ctx.files) {
      final film = home.source.film;
      expect(name, matches(RegExp(r'^srv-\w+-[0-9a-f]+\.mp4$')));
      expect(readSamples(ctx.file(name)!), {1: film.samplesOf(1), 2: film.samplesOf(2)});
    }
    expect(home.source.running, isEmpty);
    expect(ctx.logger.errors, isEmpty);
  }

  group('a film that does not play here', () {
    test('comes as a copy, which plays from here', () async {
      await ctx.take('film');
      await pumpEventQueue(times: 300);
      expectCopies(1);
      final (:source, uri: _) = ctx.of().findFile('film')!;
      expect(TitleCopy.of(source)?.audioIndex, 1);
      expect(source.container, 'wmv');
      expect(ctx.of().sumUp(ctx.of().wishes.single).phase, FetchPhase.done);
    });

    test('is offered with a guess of how much that is, and with all its tracks', () async {
      final offer = await look('film');
      expect((offer.copyCount, offer.unplayableCount, offer.refusal), (1, 0, null));
      final file = offer.titles.single.files.single;
      expect((file.canPlay, file.canCome, file.size), (false, true, offer.size));
      expect(file.source.audioStreams, hasLength(2));
      expect(home.source.asked, isEmpty);
    });

    test('has the sound that would play for this person', () async {
      ctx.findSound = (account, item, file) => account.userName == 'ann' && item.id == 'film' ? 2 : null;
      await ctx.take('film');
      expect(TitleCopy.of(ctx.of().findFile('film')!.source)?.audioIndex, 2);
    });

    test('has the sound that someone chose for it', () async {
      final offer = await look('film');
      await ctx.run(() => ctx.of().add(offer, audioIndex: 2));
      expect(TitleCopy.of(ctx.of().find('film')!.mediaSources.single)?.audioIndex, 2);
      expect(questions(), hasLength(2));

      await ctx.run(() => ctx.of().add(offer, audioIndex: 1));
      expect(questions(), hasLength(2));
      await pumpEventQueue(times: 300);
      expectCopies(1);
    });

    test('goes on after a restart, without a question', () async {
      home.source.breakAt = (piece: 3, after: 900);
      await ctx.take('film');
      await pumpEventQueue(times: 300);
      final [part] = [...ctx.folder.files.keys.where((name) => name.endsWith(unfinishedEnding))];
      home.requests.clear();

      home.source.breakAt = null;
      await ctx.restart();
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(ctx.files.single, part.replaceFirst(unfinishedEnding, ''));
      expect(questions(), isEmpty);
    });

    test('is not taken where the server does not convert for someone, who hears why', () async {
      home.policy = {'EnablePlaybackRemuxing': false};
      final offer = await look('film');
      expect((offer.copyCount, offer.unplayableCount, offer.refusal), (0, 1, CopyRefusal.notAllowed));
      expect(offer.size, 0);
      await ctx.run(() => ctx.of().add(offer));
      expect(ctx.of().wishes, isEmpty);
      expect(questions(), isEmpty);
    });

    test('is offered with the sound that needs no work where none is converted for someone', () async {
      home.policy = {'EnableAudioPlaybackTranscoding': false};
      ((home.items['film']!['MediaSources']! as List<Object?>).single! as Map<String, Object?>)['MediaStreams'] = [
        {'Type': 'Video', 'Codec': 'h264', 'Index': 0, 'BitRate': 1000},
        {'Type': 'Audio', 'Codec': 'dts', 'Index': 1, 'Channels': 6, 'Language': 'eng'},
        {'Type': 'Audio', 'Codec': 'aac', 'Index': 2, 'Channels': 2, 'Language': 'deu'},
      ];
      final offer = await look('film');
      final [file] = offer.titles.single.files;
      expect((offer.refusal, file.canCome), (CopyRefusal.notAllowed, false));
      expect(file.sounds, [2]);

      // Nobody gets another language without a word.
      await ctx.run(() => ctx.of().add(offer));
      expect(ctx.of().wishes, isEmpty);
      await ctx.run(() => ctx.of().add(offer, audioIndex: 1));
      expect(ctx.of().wishes, isEmpty);

      await ctx.run(() => ctx.of().add(offer, audioIndex: 2));
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(TitleCopy.of(ctx.of().findFile('film')!.source)?.audioIndex, 2);
    });

    test('leaves the facts of the file as they are for what is told and shown', () async {
      await ctx.take('film');
      final kept = ctx.of().find('film')!.mediaSources.single;
      expect((kept.id, kept.size, kept.mediaStreams.length), ('film', 90000, 3));
    });
  });

  group('a film with sound that does not play here', () {
    void addSound(List<Map<String, Object?>> tracks) {
      final file = {
        ...wmvOf('film', 90000),
        'Container': 'mkv',
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'h264', 'Index': 0, 'BitRate': 1000},
          for (final (index, track) in tracks.indexed)
            {'Type': 'Audio', 'Index': index + 1, 'Channels': 6, 'Language': 'eng', ...track},
        ],
      };
      home.items['film']!['MediaSources'] = [file];
      home.addFile('/Items/film/Download', 90000);
    }

    test('comes as a copy when that is the sound it begins with', () async {
      addSound([
        {'Codec': 'dts'},
        {'Codec': 'aac', 'Language': 'deu'},
      ]);
      await ctx.take('film');
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(TitleCopy.of(ctx.of().findFile('film')!.source)?.audioIndex, 1);
    });

    test('comes as it is when it begins with another track', () async {
      addSound([
        {'Codec': 'dts'},
        {'Codec': 'aac'},
      ]);
      expect((await look('film')).copyCount, 0);

      addSound([
        {'Codec': 'dts'},
        {'Codec': 'aac', 'Language': 'deu'},
      ]);
      ctx.findSound = (account, item, file) => 2;
      expect((await look('film')).copyCount, 0);
    });

    test('comes as it is where nobody converts that sound, for its other tracks', () async {
      home.policy = {'EnableAudioPlaybackTranscoding': false};
      addSound([
        {'Codec': 'dts'},
        {'Codec': 'aac', 'Language': 'deu'},
      ]);
      await ctx.take('film');
      expect(ctx.files, {'srv-film.mkv'});
    });
  });

  group('among several files', () {
    test('one that plays goes first, and nothing else is asked for a season', () async {
      home.addSeries(episodes: 1);
      final own = (home.items['s1e1']!['MediaSources']! as List<Object?>).single;
      home.items['s1e1']!['MediaSources'] = [wmvOf('larger', 5000), own];
      final offer = await look('season1', kind: DownloadKind.whole);
      expect((offer.copyCount, offer.size), (0, 100));
      expect(questions(), isEmpty);
    });

    test('of one film each is asked about, for someone may choose it', () async {
      home.items['film']!['MediaSources'] = [
        wmvOf('larger', 90000),
        {
          'Id': 'film',
          'Container': 'mkv',
          'Size': 100,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'h264'},
          ],
        },
      ];
      final offer = await look('film');
      final [larger, own] = offer.titles.single.files;
      expect((larger.copy != null, own.copy != null), (true, false));
      expect((offer.copyCount, offer.size), (0, 100));

      await ctx.run(() => ctx.of().add(offer, file: larger.source));
      await pumpEventQueue(times: 300);
      expectCopies(1);
    });

    test('a copy with the picture of its file goes before one without', () {
      TitleFile file(String id, {required bool isPictureKept}) => TitleFile(
        MediaSourceInfo.of(id: id),
        canPlay: false,
        copy: TitleCopy(recipe: '', size: 1, isPictureKept: isPictureKept),
      );
      final files = [file('vc1', isPictureKept: false), file('hevc', isPictureKept: true)];
      expect(chooseFile(files)?.source.id, 'hevc');
      expect(chooseFile(files.sublist(0, 1))?.source.id, 'vc1');
    });
  });

  test('a season comes one after the other, with those that play as they are', () async {
    home.addSeries(episodes: 10);
    for (var episode = 2; episode <= 10; episode++) {
      home.items['s1e$episode']!['MediaSources'] = [wmvOf('s1e$episode', 90000)];
    }
    final offer = await look('season1', kind: DownloadKind.whole);
    expect((offer.copyCount, offer.unplayableCount), (9, 0));
    expect(questions(), hasLength(9));
    expect(home.requests.where((request) => request.contains('Users/Me')), hasLength(1));

    await ctx.run(() => ctx.of().add(offer));
    await pumpEventQueue(times: 3000);
    expect(ctx.files, hasLength(10));
    expect(home.source.busiest, lessThanOrEqualTo(FetchLane.videos.atOnce + FetchLane.extras.atOnce));
    expect(home.source.running, isEmpty);
    expect(home.source.pieces, [
      for (var episode = 2; episode <= 10; episode++) ...[0, 1, 2, 3, 4, 5],
    ]);
  });

  group('two people', () {
    setUp(() async {
      await begin(people: ['ann', 'ben']);
      addFilm();
    });

    test('share a copy that is the same for both', () async {
      await ctx.take('film');
      await ctx.take('film', by: 'ben');
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(home.source.pieces, hasLength(6));

      await ctx.run(() => ctx.of().removeAll());
      expect(ctx.files, hasLength(1));
      await ctx.run(() => ctx.of('ben').removeAll());
      expect(ctx.files, isEmpty);
    });

    test('have two where each hears another language', () async {
      ctx.findSound = (account, item, file) => account.userName == 'ann' ? 1 : 2;
      await ctx.take('film');
      await ctx.take('film', by: 'ben');
      await pumpEventQueue(times: 600);
      expectCopies(2);
    });
  });

  test('a title that is wanted with two sounds keeps both, whatever is compared meanwhile', () async {
    home.addSeries(episodes: 1);
    home.items['s1e1']!['MediaSources'] = [wmvOf('s1e1', 90000)];
    home.addFile('/Items/s1e1/File', 90000);
    home.source.breakAt = (piece: 3, after: 900);
    await ctx.take('season1', kind: DownloadKind.whole);
    final offer = await look('s1e1');
    await ctx.run(() => ctx.of().add(offer, audioIndex: 2));
    Iterable<int?> sounds() =>
        ctx.of().wishes.map((wish) => TitleCopy.of(wish.titles.single.mediaSources.single)?.audioIndex);
    expect(sounds(), [1, 2]);

    home.source.breakAt = null;
    await ctx.run(ctx.downloads.refresh);
    await ctx.time.pass(fetchFirstPause);
    await pumpEventQueue(times: 600);
    expect(sounds(), [1, 2]);
    expectCopies(2);
  });

  group('taken again', () {
    test('a season keeps the copies that are here, though the server would make others by now', () async {
      home.addSeries(episodes: 3);
      for (var episode = 1; episode <= 3; episode++) {
        home.items['s1e$episode']!['MediaSources'] = [wmvOf('s1e$episode', 90000)];
      }
      final last = home.items.remove('s1e3')!;
      await ctx.take('season1', kind: DownloadKind.whole);
      await pumpEventQueue(times: 600);
      expectCopies(2);
      final before = ctx.files;

      home.items['s1e3'] = last;
      home.source.pieces.clear();
      ctx.findSound = (account, item, file) => 2;
      final offer = await look('season1', kind: DownloadKind.whole);
      expect([for (final title in offer.titles) title.isHere], [true, true, false]);
      await ctx.run(() => ctx.of().add(offer));
      await pumpEventQueue(times: 600);
      expectCopies(3);
      expect(ctx.files, containsAll(before));
      expect(home.source.pieces, hasLength(6));
    });

    test('a film that is here only comes with the sound that someone chooses', () async {
      await ctx.take('film');
      await pumpEventQueue(times: 300);
      final before = ctx.files;
      ctx.findSound = (account, item, file) => 2;
      final offer = await look('film');
      final [file] = offer.titles.single.files;
      await ctx.run(() => ctx.of().add(offer, file: file.source, audioIndex: 1));
      expect(ctx.files, before);
      await ctx.run(() => ctx.of().add(offer, file: file.source, audioIndex: 2));
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(ctx.files, isNot(before));
    });

    test('a film that is here only comes in the version that someone chooses', () async {
      home.add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
      home.items['film']!['MediaSources'] = [
        wmvOf('film', 90000),
        ...home.items['other']!['MediaSources']! as List<Object?>,
      ];
      final offer = await look('film');
      final [larger, other] = offer.titles.single.files;
      await ctx.run(() => ctx.of().add(offer, file: larger.source));
      await pumpEventQueue(times: 300);
      expectCopies(1);
      await ctx.run(() => ctx.of().add(offer));
      expectCopies(1);
      await ctx.run(() => ctx.of().add(offer, file: other.source));
      expect(ctx.files, {'srv-other.mkv'});
    });
  });

  group('when the server has changed', () {
    setUp(() async {
      home.source.breakAt = (piece: 3, after: 900);
      await ctx.take('film');
      await pumpEventQueue(times: 300);
      home.source.breakAt = null;
      home.requests.clear();
    });

    test('a copy of the same file goes on', () async {
      home.source.pieces.clear();
      await ctx.run(ctx.downloads.refresh);
      await ctx.time.pass(fetchFirstPause);
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(home.source.pieces.first, 2);
      expect(questions(), isEmpty);
    });

    test('a copy of another file begins anew, with the sound it was to have', () async {
      final offer = await look('film');
      home.source.breakAt = (piece: 3, after: 900);
      await ctx.run(() => ctx.of().add(offer, audioIndex: 2));
      home.source
        ..breakAt = null
        ..pieces.clear();
      addFilm(bytes: 95000, seed: 7);
      await ctx.run(ctx.downloads.refresh);
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(home.source.pieces.first, 0);
      expect(ctx.folder.files.keys.where((name) => name.endsWith(unfinishedEnding)), isEmpty);
      expect(TitleCopy.of(ctx.of().findFile('film')!.source)?.audioIndex, 2);
    });

    test('a copy of another file begins anew by itself, and is no mixture of both', () async {
      addFilm(bytes: 95000, seed: 7);
      await ctx.time.pass(fetchFirstPause);
      await pumpEventQueue(times: 600);
      expectCopies(1);
      expect(ctx.of().find('film')!.mediaSources.single.size, 95000);
    });

    test('a file that plays here by now comes itself', () async {
      home.add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
      await ctx.run(ctx.downloads.refresh);
      await pumpEventQueue(times: 300);
      expect(ctx.files, {'srv-film.mkv'});
    });

    test('a copy has its own sound also after the server has counted the tracks anew', () async {
      home.items['film']!['MediaSources'] = [withWordsBeside(wmvOf('film', 90000))];
      await ctx.run(ctx.downloads.refresh);
      await ctx.time.pass(fetchFirstPause);
      await pumpEventQueue(times: 300);
      expectCopies(1);
      final (:source, uri: _) = ctx.of().findFile('film')!;
      expect(TitleCopy.of(source)?.audioIndex, 2);
      expect(Uri.parse(TitleCopy.of(source)!.recipe).queryParameters['AudioStreamIndex'], '2');
    });

    for (final (name, bytes, status) in [
      ('cannot be made that way', 90000, 404),
      ('is another file by now', 95000, 200),
    ]) {
      test('a version that someone chose stays that one when it $name', () async {
        home.source.statuses['/videos/film/master.m3u8'] = status;
        home.add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
        home.items['film']!['MediaSources'] = [
          wmvOf('film', bytes),
          ...home.items['other']!['MediaSources']! as List<Object?>,
        ];
        home.addFile('/Items/film/File', bytes);
        await ctx.time.pass(fetchFirstPause);
        await pumpEventQueue(times: 300);

        home.source.statuses.clear();
        await ctx.run(ctx.downloads.refresh);
        await pumpEventQueue(times: 600);
        expectCopies(1);
        expect(ctx.of().find('film')!.mediaSources.single.id, 'film');
      });
    }

    test('a film that is not converted for someone any more says so', () async {
      home.source.statuses['/videos/film/master.m3u8'] = 403;
      await ctx.time.pass(fetchFirstPause);
      await pumpEventQueue(times: 300);
      expect(ctx.of().sumUp(ctx.of().wishes.single).problem, FetchProblem.notAllowed);
    });

    test('one that the server cannot make that way any more is asked for again', () async {
      home.source.statuses['/videos/film/master.m3u8'] = 404;
      await ctx.time.pass(fetchFirstPause);
      await pumpEventQueue(times: 300);
      expect(ctx.of().sumUp(ctx.of().wishes.single).problem, FetchProblem.gone);

      home.source.statuses.clear();
      await ctx.run(ctx.downloads.refresh);
      await pumpEventQueue(times: 300);
      expectCopies(1);
      expect(questions(), hasLength(1));
    });
  });

  test('a song that does not play here comes as one that does', () async {
    home.add({'Id': 'song', 'Type': 'Audio'});
    home.items['song']!['MediaSources'] = [
      {
        'Id': 'song',
        'Container': 'wma',
        'Size': 1000,
        'MediaStreams': [
          {'Type': 'Audio', 'Codec': 'wmav2', 'Index': 0},
        ],
      },
    ];
    await ctx.take('song');
    await pumpEventQueue(times: 300);
    expect(ctx.folder.files.keys.where((name) => name.startsWith('srv-song-')), [endsWith('.m4a')]);
    expect(ctx.of().titles.single.id, 'song');
  });
}
