import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_music.dart';
import 'fakes.dart';
import 'media_tree_context.dart';

/// What of an entry says what it is about.
typedef _Shown = (String? heading, String title, String detail, String id);

Future<List<_Shown>> _show(TreeContext ctx, String id) async => [
  for (final MediaEntry(:heading, :title, :detail, :id) in await ctx.tree.open(id)) (heading, title, detail, id),
];

void main() {
  group('films and TV', () {
    test('have what someone would go on with first, and then the places', () async {
      final ctx = TreeContext([
        aFilm('Half', year: 2019, heard: 30),
        aFilm('Whole', year: 2020),
        aFilm('Clip', type: 'MusicVideo'),
        aSeries('Show'),
        anEpisode('Show', 1, isPlayed: true),
        anEpisode('Show', 2),
        aSeries('Never begun'),
        anEpisode('Never begun', 1),
      ]);
      ctx.server.channels.addAll([aChannel('1', 'One'), aChannel('2', 'Two', isFavorite: true, isOn: 'News')]);

      expect(await _show(ctx, 'watch'), const <_Shown>[
        ('leftHalfway', 'Half', '2019', 'play/film/film Half'),
        ('nextUp', 'Show', 'S1 E2 · Part 2', 'play/episode/Show 1 2'),
        ('favoriteChannels', '2  Two', 'News', 'play/channel/channel 2'),
        ('watch', 'films', '', 'films'),
        ('watch', 'series', '', 'series'),
        ('watch', 'videos', '', 'videos'),
        ('watch', 'channels', '', 'channels'),
        ('watch', 'recordings', '', 'recordings'),
      ]);
      expect((await ctx.tree.open('watch')).first.progress, 0.5);
    });

    for (final (name, items, places) in [
      ('films only', [aFilm('One')], ['films']),
      ('series only', [aSeries('One'), anEpisode('One', 1)], ['series']),
      ('home videos only', [aFilm('One', type: 'Video')], ['videos']),
    ]) {
      test('names no place that holds nothing, with $name', () async {
        final ctx = TreeContext(items);

        expect([for (final (_, _, _, id) in await _show(ctx, 'watch')) id], places);
        expect(ctx.server.to('/LiveTv/Channels'), isEmpty);
      });
    }

    test(
      'say that there is nothing where there are neither',
      () => expectLater(TreeContext([aSong('One')]).tree.open('watch'), failsWith(MediaProblem.nothingHere)),
    );

    test('change with what is on', () async {
      final ctx = TreeContext();
      ctx.tree.changes.listen(ctx.changes.add);

      ctx.left(['song One']);
      ctx.left(['film Half'], type: 'Movie');
      ctx.left(['song One']);

      expect(ctx.changes, ['home', 'home', 'watch', 'home', 'watch']);
    });
  });

  group('a series', () {
    test('has the episode to go on with above all of them, by season and with specials last', () async {
      final ctx = TreeContext([
        aSeries('Show'),
        anEpisode('Show', 1, season: 0),
        anEpisode('Show', 1, isPlayed: true),
        anEpisode('Show', 2, heard: 15),
        anEpisode('Show', 1, season: 2),
      ]);

      expect(await _show(ctx, 'series/series Show'), const <_Shown>[
        (null, 'goOn', 'S1 E2 · Part 2', 'play/series/series Show'),
        ('Season 1', 'Part 1', 'S1 E1', 'play/episode/Show 1 1'),
        ('Season 1', 'Part 2', 'S1 E2', 'play/episode/Show 1 2'),
        ('Season 2', 'Part 1', 'S2 E1', 'play/episode/Show 2 1'),
        ('Specials', 'Part 1', 'S0 E1', 'play/episode/Show 0 1'),
      ]);
      expect(
        [for (final entry in await ctx.tree.open('series/series Show')) entry.progress],
        [0.25, 1, 0.25, null, null],
      );
    });

    test('of more episodes than fit shows those around the next one', () async {
      final ctx = TreeContext([
        aSeries('Long'),
        for (var number = 1; number <= 500; number++) anEpisode('Long', number, isPlayed: number < 400),
      ]);

      final entries = await ctx.tree.open('series/series Long');

      expect(entries, hasLength(mediaListLimit));
      expect(entries.skip(1).map((entry) => entry.id), contains('play/episode/Long 1 400'));
    });
  });

  group('playing', () {
    late TreeContext ctx;
    setUp(() {
      ctx = TreeContext([
        aFilm('Half', heard: 30),
        aSeries('Show'),
        anEpisode('Show', 1, isPlayed: true),
        anEpisode('Show', 2, heard: 15),
        anEpisode('Show', 3),
      ]);
      ctx.server.channels.add(aChannel('1', 'One'));
      ctx.server.recordingNow.add(aFilm('Match', type: 'Recording'));
    });

    for (final (id, ids, minutes) in [
      ('play/film/film Half', ['film Half'], 30),
      ('play/episode/Show 1 2', ['Show 1 2', 'Show 1 3'], 15),
      ('play/episode/Show 1 3', ['Show 1 3'], 0),
      ('play/series/series Show', ['Show 1 2', 'Show 1 3'], 15),
      ('play/channel/channel 1', ['channel 1'], 0),
      ('play/recording/film Match', ['film Match'], 0),
    ]) {
      test('$id is the sound from where it was left, and what comes after it', () async {
        final play = await ctx.tree.play(id);

        expect(describePlay(play), ids);
        expect(play.from ?? Duration.zero, Duration(minutes: minutes));
        expect(play.items.map((item) => item.isSoundAlone), everyElement(isTrue));
      });
    }

    test('goes on with the film of last time, where the server knows someone to be', () async {
      ctx.left(['film Half'], type: 'Movie', position: const Duration(minutes: 10));

      final play = await ctx.tree.play(MediaTree.goOn);

      expect((play.items.single.isSoundAlone, play.from), (true, const Duration(minutes: 30)));
    });

    test('goes on at the remembered place, which is too close to the beginning for the server', () async {
      ctx.left(['Show 1 3'], type: 'Episode', position: const Duration(seconds: 40));

      expect((await ctx.tree.play(MediaTree.goOn)).from, const Duration(seconds: 40));
    });

    group('goes on after what someone finished elsewhere', () {
      /// An episode of the series, seen to its end on this day of January.
      Map<String, Object?> seen(int number, int day) =>
          anEpisode('Show', number, isPlayed: true, at: DateTime.utc(2026, 1, day));

      for (final (name, episodes, index, minutes, expected, from) in [
        ('with the next one', [seen(1, 9), anEpisode('Show', 2)], 0, 25, 'Show 1 2', 0),
        ('with the one they are in by now', [seen(1, 8), anEpisode('Show', 2, heard: 10)], 0, 25, 'Show 1 2', 10),
        ('past others they saw since', [seen(1, 7), seen(2, 8), anEpisode('Show', 3)], 0, 25, 'Show 1 3', 0),
        ('with the next one, though they know it from before', [seen(1, 9), seen(2, 3)], 0, 25, 'Show 1 2', 0),
        ('from the beginning, when that was the last one', [seen(1, 7), seen(2, 8)], 1, 25, 'Show 1 1', 0),
        ('past the one that was only next', [seen(1, 7), seen(2, 8), anEpisode('Show', 3)], 1, 0, 'Show 1 3', 0),
        ('with the one that is next, though they know it', [seen(1, 7), seen(2, 3), seen(3, 4)], 1, 0, 'Show 1 2', 0),
        ('from the beginning, when all was heard here', [seen(1, 7), seen(2, 8)], 0, 0, 'Show 1 1', 0),
      ]) {
        test(name, () async {
          final ctx = TreeContext(episodes)
            ..left(
              [for (final episode in episodes) episode['Id']! as String],
              index: index,
              type: 'Episode',
              position: Duration(minutes: minutes),
            );

          final play = await ctx.tree.play(MediaTree.goOn);

          expect((describePlay(play).first, play.from), (expected, Duration(minutes: from)));
        });
      }

      test('and begins the only film anew', () async {
        final ctx = TreeContext([aFilm('Over', isPlayed: true)])
          ..left(['film Over'], type: 'Movie', position: const Duration(minutes: 40));

        final play = await ctx.tree.play(MediaTree.goOn);

        expect((describePlay(play).single, play.from), ('film Over', Duration.zero));
      });

      test('but not after a clip, which the server calls seen as soon as someone leaves it', () async {
        final ctx = TreeContext([aFilm('Clip', type: 'MusicVideo', isPlayed: true, minutes: 4), aSong('One')])
          ..left(['film Clip', 'song One'], type: 'MusicVideo', position: const Duration(minutes: 2));

        final play = await ctx.tree.play(MediaTree.goOn);

        expect((describePlay(play).first, play.from), ('film Clip', const Duration(minutes: 2)));
      });
    });

    test('goes on with a song, and only with the sound of the videos beside it', () async {
      final ctx = TreeContext([aSong('One'), aFilm('Clip', type: 'MusicVideo')])..left(['song One', 'film Clip']);

      final play = await ctx.tree.play(MediaTree.goOn);

      expect([for (final item in play.items) (item.id, item.isHeard)], [('song One', true), ('film Clip', true)]);
    });

    group('goes on with a film in several files', () {
      TreeContext leave(String partId, {bool isPartOver = false, int heard = 0}) {
        final at = DateTime.utc(2026);
        // The server calls each file seen by itself.
        final ctx = TreeContext([aFilm('Long', isPlayed: true, at: at), aFilm('Next')])
          ..left(['film Long', 'film Next'], partId: partId, type: 'Video', position: const Duration(minutes: 10));
        ctx.server.answers['GET /Videos/film%20Long/AdditionalParts'] = {
          'Items': [
            aFilm('Long 2', type: 'Video', heard: heard, isPlayed: isPartOver, at: at),
            aFilm('Long 3', type: 'Video'),
          ],
        };
        return ctx;
      }

      for (final (name, heard, isOver, partId, minutes) in [
        ('in the file that was on', 0, false, 'film Long 2', 10),
        ('where the server knows someone to be in it', 30, false, 'film Long 2', 30),
        ('in the one after it, when that was finished elsewhere', 0, true, 'film Long 3', 0),
      ]) {
        test(name, () async {
          final play = await leave('film Long 2', heard: heard, isPartOver: isOver).tree.play(MediaTree.goOn);

          expect(describePlay(play), ['film Long', 'film Next']);
          expect((play.parts?.files[play.parts!.start].id, play.from), (partId, Duration(minutes: minutes)));
          expect([...play.items, ...play.parts!.files].map((item) => item.isSoundAlone), everyElement(isTrue));
        });
      }

      test('from its beginning, when that file is gone', () async {
        final play = await leave('film Long 9').tree.play(MediaTree.goOn);

        expect((describePlay(play).first, play.parts, play.from), ('film Long', null, Duration.zero));
      });
    });

    test('of something that is gone says so', () async {
      for (final id in ['play/film/x', 'play/episode/x', 'play/channel/x', 'play/series/x']) {
        await expectLater(ctx.tree.play(id), failsWith(MediaProblem.nothingHere), reason: id);
      }
    });
  });

  test('recordings have those that are being made first, and each only once', () async {
    final ctx = TreeContext();
    ctx.server.recordingNow.add(aFilm('Match', type: 'Recording'));
    ctx.server.recorded.addAll([aFilm('Match', type: 'Recording'), aFilm('Old', type: 'Recording')]);

    expect(await _show(ctx, 'recordings'), const <_Shown>[
      ('recordingNow', 'Match', '', 'play/recording/film Match'),
      ('recordings', 'Old', '', 'play/recording/film Old'),
    ]);
  });

  group('without the list of channels', () {
    /// Someone with a favourite channel, whose server [answers] so when it is asked for channels.
    TreeContext newContext(Object? answers) {
      final ctx = TreeContext([aSong('Harbour'), aSong('Harbour Lights'), aFilm('Port')]);
      ctx.server.channels.add(aChannel('1', 'Harbour One', isFavorite: true));
      ctx.server.answers['GET /LiveTv/Channels'] = answers;
      return ctx;
    }

    for (final (name, answers, wait) in [
      ('which failed', 500, Duration.zero),
      ('which does not come', Completer<Object?>(), mediaChannelWait),
    ]) {
      Future<T> ask<T>(Future<T> Function() ask) async {
        final timers = HeldTimers();
        final answer = timers.run(ask);
        await timers.elapse(wait);
        await timers.elapse(wait);
        return await answer.timeout(const Duration(seconds: 1));
      }

      test('$name, everything else is found', () async {
        final ctx = newContext(answers);

        for (final (words, id) in [('lights', 'song Harbour Lights'), ('por', 'film Port')]) {
          expect(describePlay(await ask(() => ctx.tree.playWish(MediaWish(words: words)))).first, id);
          expect((await ask(() => ctx.tree.search(words))).single.title, id.split(' ').skip(1).join(' '));
        }
        expect(ctx.logger.notes, isNotEmpty);
      });

      test('$name, there still are films', () async {
        final entries = await ask(() => newContext(answers).tree.open('watch'));

        expect(entries.map((entry) => entry.id), ['films', 'channels', 'recordings']);
      });
    }

    test('what is called just so plays, and nobody asks for them', () async {
      final ctx = newContext(500);

      expect(describePlay(await ctx.tree.playWish(const MediaWish(words: 'harbour'))).first, 'song Harbour');
      expect(ctx.server.to('/LiveTv/Channels'), isEmpty);
    });
  });

  for (final id in ['watch', 'recordings', 'series/x']) {
    test('$id says that the server is away', () async {
      final ctx = TreeContext();
      for (final path in ['/Items', '/UserViews', '/LiveTv/Recordings', '/Shows/NextUp', '/Shows/x/Episodes']) {
        ctx.server.answers['GET $path'] = const ServerUnreachable('gone');
      }

      await expectLater(ctx.tree.open(id), failsWith(MediaProblem.serverAway));
    });
  }

  group('channels', () {
    test('come by number, the favourites first, with what is on', () async {
      final ctx = TreeContext();
      ctx.server.channels.addAll([
        aChannel('1', 'One', isOn: 'News'),
        aChannel('2', 'Two', isFavorite: true),
        aChannel('10', 'Ten'),
      ]);

      expect(await _show(ctx, 'channels'), const <_Shown>[
        ('favoriteChannels', '2  Two', '', 'play/channel/channel 2'),
        ('allChannels', '1  One', 'News', 'play/channel/channel 1'),
        ('allChannels', '10  Ten', '', 'play/channel/channel 10'),
      ]);
    });

    test('are asked for again once something else may be on', () async {
      final ctx = TreeContext();
      ctx.server.channels.add(aChannel('1', 'One', isOn: 'News'));
      await ctx.tree.open('channels');
      await ctx.tree.open('channels');
      expect(ctx.server.to('/LiveTv/Channels'), hasLength(1));

      ctx.server.channels[0] = aChannel('1', 'One', isOn: 'Weather');
      ctx.now = ctx.now.add(mediaRecentsRest);

      expect((await _show(ctx, 'channels')).single.$3, 'Weather');
    });

    test('beside films are only the favourites, and no more is asked for', () async {
      final ctx = TreeContext();
      ctx.server.channels.addAll([aChannel('1', 'One'), aChannel('2', 'Two', isFavorite: true, isOn: 'News')]);

      expect((await _show(ctx, 'watch')).first, ('favoriteChannels', '2  Two', 'News', 'play/channel/channel 2'));
      final asked = ctx.server.to('/LiveTv/Channels').single.uri.queryParameters;
      expect((asked['isFavorite'], asked['limit']), ('true', '$mediaRecentLimit'));
    });

    test('are what plays where only a song is called something longer', () async {
      final ctx = TreeContext([aSong('City Lights')]);
      ctx.server.channels.addAll([aChannel('1', 'City'), aChannel('2', 'City Lights Two')]);

      expect(describePlay(await ctx.tree.playWish(const MediaWish(words: 'city'))), ['channel 1']);
      expect(describePlay(await ctx.tree.playWish(const MediaWish(words: 'lights'))), ['song City Lights']);
    });

    test('are found by what someone says, and only asked for where there are some', () async {
      final ctx = TreeContext([aSong('Harbour')]);
      expect(await ctx.play((await ctx.tree.search('harbour')).single.id), ['song Harbour']);
      expect(ctx.server.to('/LiveTv/Channels'), isEmpty);

      final other = TreeContext();
      other.server.channels.addAll([aChannel('1', 'Harbour One'), aChannel('2', 'City')]);
      final play = await other.tree.playWish(const MediaWish(words: 'harbour one'));
      expect((play.items.single.id, play.items.single.isSoundAlone), ('channel 1', true));
    });
  });
}
