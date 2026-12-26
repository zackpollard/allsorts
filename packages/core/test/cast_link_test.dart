import 'dart:async';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'cast_context.dart';

void main() {
  group('a film', () {
    check('goes there with its place, and stands still until it moves there', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5, wait: second);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.remote.position, minute * 5);
      expect(ctx.last!.step, CastStep.starting);

      await ctx.time.pass(second * 10);
      expect(ctx.remote.position, greaterThan(minute * 5 + second * 8));
      expect(ctx.remote.position, lessThan(minute * 5 + second * 11));
      expect(ctx.last!.step, CastStep.ready);
      expect(ctx.told, ['PlayNow']);
    });

    check('goes there without its name, and is shown here with all we know', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], start: 1, from: minute * 5);

      expect(ctx.lastOptions, {
        'items': [
          {'Id': 'a', 'Type': 'Movie', 'MediaType': 'Video', 'IsFolder': false},
          {'Id': 'b', 'Type': 'Movie', 'MediaType': 'Video', 'IsFolder': false},
        ],
        'startIndex': 1,
        'startPositionTicks': (minute * 5).inTicks,
      });
      expect(ctx.remote.item!.name, 'Film b');
      expect(ctx.remote.queue.value.index, 1);
      expect(ctx.remote.queue.value.items.map((item) => item.name), ['Film a', 'Film b']);
      expect(ctx.remote.audioStreams, hasLength(2));
      expect(ctx.server.to('/Items'), isEmpty);
      expect(ctx.starts, 1);
    });

    check('is told once more when the page did not hear it', (ctx) async {
      ctx.newPage = () => ctx.makePage(deaf: 1);
      await ctx.cast();
      await ctx.play(['a'], wait: second * 12);

      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.isPlaying, isTrue);
      expect(ctx.last!.step, CastStep.ready);
    });

    check('is told every two seconds while the page says nothing', (ctx) async {
      ctx.newPage = () => ctx.makePage(wakes: second * 9);
      await ctx.cast();
      await ctx.play(['a'], wait: second * 14);

      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.isPlaying, isTrue);
    });

    check('is given up when the page never says anything', (ctx) async {
      ctx.newPage = () => ctx.makePage(wakes: null);
      await ctx.cast();
      await ctx.play(['a'], wait: second * 25);

      expect(ctx.news, ['connecting', 'starting', 'ready', 'starting', 'gaveUp!']);
      final words = ctx.device.asked.where((message) => message.words?['command'] == 'PlayNow');
      expect(words, hasLength(castTries));
      await ctx.time.pass(second * 5);
      expect(ctx.remote.item, isNull);
    });

    check('has a reason when the device does not get to the server', (ctx) async {
      await ctx.cast();
      ctx.isCutOff = true;
      await ctx.play(['a'], wait: second * 24);
      expect(ctx.last!.step, CastStep.starting);

      await ctx.time.pass(second * 3);

      expect(ctx.last!.trouble, CastTrouble.outOfReach);
      expect('${ctx.last!.server}', 'http://192.168.1.2');
      expect(ctx.told, ['PlayNow', 'PlayNow']);
      expect(ctx.device.page, isNull);
      expect(ctx.sut.current.value, isNotNull);
    });

    check('has the same reason when the page says so itself', (ctx) async {
      await ctx.cast();
      ctx.isStreamless = true;
      await ctx.play(['a'], wait: second);

      expect(ctx.last!.trouble, CastTrouble.outOfReach);
    });

    check('that the server converts too slowly is said to be late, and then given up', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => minute);
      await ctx.cast();
      await ctx.play(['e1'], from: minute * 5, wait: second * 24);
      expect(ctx.last!.step, CastStep.starting);

      await ctx.time.pass(second * 3);
      expect(ctx.last!.step, CastStep.waiting);
      expect(ctx.remote.item!.id, 'e1');
      expect(ctx.remote.position, minute * 5);

      await ctx.time.pass(second * 20);
      expect(ctx.last!.trouble, CastTrouble.gaveUp);
      expect(ctx.told, ['PlayNow']);

      await ctx.time.pass(minute);
      expect(ctx.remote.item, isNull);
      await ctx.sut.takeBack();
      await ctx.time.settle();
      expect(ctx.playing.playing, 'e1');
      expect(ctx.player.playback.position.value, minute * 5);
    });

    group('that the server cannot convert in time', () {
      Json newLargeFilm(int bitrate) => {
        ...newFilm('a'),
        'MediaSources': [
          {'Id': 'other', 'Bitrate': 1},
          {'Id': 'a', 'Bitrate': bitrate},
        ],
      };

      /// Below 10 Mbit/s the first of it comes after 8 seconds, and otherwise too late.
      void slowDown(CastContext ctx, {int bitrate = 26000000}) {
        ctx.newPage = () => ctx.makePage(takes: (bitrate) => bitrate! > castLessBitrate ? second * 100 : second * 8);
        ctx.server.answers['GET /Items/a'] = newLargeFilm(bitrate);
      }

      check('comes with less, from the same place and with the same tracks', (ctx) async {
        slowDown(ctx);
        await ctx.cast();
        await ctx.play(
          ['a', 'b'],
          from: minute * 5,
          tracks: const TrackChoice(sourceId: 'a', audioIndex: 2),
          wait: second * 16,
        );
        expect(ctx.told, ['PlayNow', 'PlayNow']);
        expect(ctx.pages, hasLength(2));
        expect(ctx.last!.step, CastStep.starting);
        expect(ctx.remote.position, minute * 5);

        await ctx.time.pass(second * 9);

        expect(ctx.last!.step, CastStep.ready);
        expect(ctx.page.stream!.audio, 2);
        expect(ctx.page.place, greaterThanOrEqualTo(5 * 60));
        expect(ctx.bitrates, [castBitrate, castLessBitrate]);
        expect(ctx.conversions, hasLength(1));

        unawaited(ctx.remote.next());
        await ctx.time.pass(second * 12);
        expect(ctx.page.itemId, 'b');
        expect(ctx.bitrates.last, castLessBitrate);
        expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
      });

      group('and says so', () {
        /// It makes 4K with its processor, and has not a single picture of that yet.
        const struggling = {
          'Width': 3840,
          'Height': 1600,
          'IsVideoDirect': false,
          'HardwareAccelerationType': 'none',
          'Framerate': 0,
        };

        Future<List<int?>> playFor(CastContext ctx, Duration wait, Json said) async {
          slowDown(ctx);
          ctx.converting = said;
          await ctx.cast();
          await ctx.play(['a'], wait: wait);
          return ctx.bitrates;
        }

        check('comes with less earlier', (ctx) async {
          expect(await playFor(ctx, second * 12, struggling), [castBitrate, castLessBitrate]);
          await ctx.time.pass(second * 10);

          expect(ctx.last!.step, CastStep.ready);
          expect(ctx.bitrates, hasLength(2));
        });

        check('waits for the first picture before that', (ctx) async {
          expect(await playFor(ctx, second * 7, struggling), [castBitrate]);
        });

        for (final (what, said) in [
          ('has the first of it', {'Framerate': 0.6}),
          ('has a chip for that', {'HardwareAccelerationType': 'vaapi'}),
          ('leaves the picture as it is', {'IsVideoDirect': true}),
          ('makes no more than 1080p', {'Width': 1920, 'Height': 1080}),
          ('is done with that', {'Framerate': null}),
        ]) {
          check('gets its time when it $what', (ctx) async {
            expect(await playFor(ctx, second * 11, {...struggling, ...said}), [castBitrate]);
            await ctx.time.pass(second * 5);

            expect(ctx.bitrates, [castBitrate, castLessBitrate]);
          });
        }
      });

      check('is tried with less only once, and is late since it was asked for', (ctx) async {
        slowDown(ctx);
        ctx.newPage = () => ctx.makePage(takes: (_) => minute);
        await ctx.cast();
        await ctx.play(['a'], wait: second * 24);
        expect(ctx.last!.step, CastStep.starting);
        await ctx.time.pass(second * 2);
        expect(ctx.last!.step, CastStep.waiting);

        await ctx.time.pass(second * 40);

        expect(ctx.last!.trouble, CastTrouble.gaveUp);
        expect(ctx.told, ['PlayNow', 'PlayNow']);
      });

      check('is left alone when it has moved before', (ctx) async {
        slowDown(ctx);
        ctx.newPage = ctx.makePage;
        await ctx.cast();
        await ctx.play(['a']);

        ctx.page.change('BUFFERING');
        await ctx.time.pass(second * 30);

        expect(ctx.told, ['PlayNow']);
        expect(ctx.last!.step, CastStep.waiting);
      });

      check('gets all of it again with the next one that somebody chooses', (ctx) async {
        slowDown(ctx);
        await ctx.cast();
        await ctx.play(['a'], wait: second * 30);

        ctx.page.takes = (_) => second;
        await ctx.play(['b']);

        expect(ctx.bitrates, [castBitrate, castLessBitrate, castBitrate]);
      });

      for (final (what, limit, prepare) in <(String, int?, void Function(CastContext ctx))>[
        ('has no more than that', null, (ctx) => slowDown(ctx, bitrate: castLessBitrate)),
        ('may not have more than that', castLessBitrate, slowDown),
        (
          'is of a size that the server does not tell',
          null,
          (ctx) {
            slowDown(ctx);
            ctx.server.answers['GET /Items/a'] = const ServerUnreachable('busy');
          },
        ),
      ]) {
        check('goes on as it is when it $what', (ctx) async {
          prepare(ctx);
          ctx
            ..bitrate = limit
            ..newPage = () => ctx.makePage(takes: (_) => second * 30);
          await ctx.cast();
          await ctx.play(['a'], wait: second * 35);

          expect(ctx.told, ['PlayNow']);
          expect(ctx.remote.isPlaying, isTrue);
        });
      }
    });

    group('whose page the device does not begin with right after the last one', () {
      /// One film loads there, and [id] is chosen instead of it. The device refuses for so [long].
      Future<void> replace(CastContext ctx, String id, Duration long, {required Duration wait}) async {
        ctx.newPage = () => ctx.makePage(takes: (_) => second * 40);
        await ctx.cast();
        await ctx.play(['a'], wait: second * 5);
        expect(ctx.page.isLoading, isTrue);
        ctx
          ..device.rest = long
          ..device.asked.clear()
          ..newPage = ctx.makePage
          ..news.clear();
        await ctx.play([id], wait: wait);
      }

      int countLaunches(CastContext ctx) => ctx.deviceWords().where((word) => word == 'LAUNCH').length;

      check('comes as soon as it does', (ctx) async {
        await replace(ctx, 'b', second * 2, wait: second * 7);

        expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
        expect(ctx.news, ['ready']);
        expect(countLaunches(ctx), 9);
      });

      check('is not held up where it begins at once', (ctx) async {
        await replace(ctx, 'b', Duration.zero, wait: const Duration(milliseconds: 2200));

        expect(ctx.pages, hasLength(2));
        expect(ctx.told.last, 'PlayNow');
        expect(countLaunches(ctx), 1);
      });

      check('gives way to the one that is chosen meanwhile', (ctx) async {
        await replace(ctx, 'b', second * 2, wait: second);
        await ctx.play(['c'], wait: second * 6);

        expect((ctx.page.itemId, ctx.page.state), ('c', 'PLAYING'));
        expect(ctx.told, ['PlayNow', 'PlayNow']);
        expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
      });

      check('gives way to a stop', (ctx) async {
        await replace(ctx, 'b', second * 2, wait: second);
        unawaited(ctx.remote.stop());
        await ctx.time.pass(castLaunchInterval);
        final asked = countLaunches(ctx);
        await ctx.time.pass(second * 10);

        expect(countLaunches(ctx), asked);
        expect(ctx.device.page, isNull);
        expect(ctx.news, ['ready']);
      });

      check('gives way to another device', (ctx) async {
        await replace(ctx, 'b', minute, wait: second);
        final chosen = ctx.choose(kitchen);
        await ctx.time.pass(second * 3);

        expect(await chosen, isTrue);
        expect(ctx.devices['kitchen']!.page, isNotNull);
        await ctx.time.pass(minute * 2);
        expect(ctx.device.page, isNull);
      });

      check('comes although the phone is put away', (ctx) async {
        await replace(ctx, 'b', second * 2, wait: second);
        ctx.sut.release();
        await ctx.time.pass(second * 7);

        expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
        expect(ctx.device.lines, 0);
        expect(ctx.ended, isEmpty);
      });

      check('is a trouble after five seconds, and is tried again when somebody wants that', (ctx) async {
        await replace(ctx, 'b', second * 20, wait: second * 5);
        expect(ctx.news, isEmpty);
        await ctx.time.pass(second);

        expect(ctx.news, ['refused!']);
        expect(ctx.remote.item, isNull);
        expect((ctx.sut.canTryAgain, ctx.sut.canTakeBack), (true, true));

        await ctx.time.pass(second * 15);
        unawaited(ctx.sut.tryAgain());
        await ctx.time.pass(second * 6);

        expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
        expect(ctx.news, ['refused!', 'starting', 'ready']);
        expect(ctx.sut.canTryAgain, isFalse);
        final asked = [...ctx.told];
        await ctx.sut.tryAgain();
        expect(ctx.told, asked);
      });

      check('is a trouble too when it was asked for with less', (ctx) async {
        ctx
          ..newPage = (() => ctx.makePage(takes: (_) => minute))
          ..server.answers['GET /Items/a'] = {
            ...newFilm('a'),
            'MediaSources': [
              {'Id': 'a', 'Bitrate': 26000000},
            ],
          };
        await ctx.cast();
        ctx.device.rest = minute;
        await ctx.play(['a'], from: minute * 5, wait: second * 20);

        expect(ctx.last!.trouble, CastTrouble.refused);
        await ctx.sut.takeBack();
        await ctx.time.settle();
        expect(ctx.playing.playing, 'a');
        expect(ctx.player.playback.position.value - minute * 5, lessThan(second * 2));
      });
    });

    check('that stops right away is a trouble, and can go on here', (ctx) async {
      ctx.newPage = () => ctx.makePage(stopsAtOnce: true);
      await ctx.cast();
      await ctx.play(['e1'], from: minute * 5);

      expect(ctx.last!.trouble, CastTrouble.stopped);

      await ctx.sut.takeBack();
      await ctx.time.settle();
      expect(ctx.playing.playing, 'e1');
      expect(ctx.player.playback.position.value - minute * 5, lessThan(second * 2));
    });

    check('that ends is no trouble', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 39);
      await ctx.time.pass(minute * 2);

      expect(ctx.news.last, 'ready');
      expect(ctx.remote.item, isNull);
      expect(ctx.places['a'], minute * 40);
      expect(ctx.isListed(), isFalse);
      expect(ctx.stops, ['a']);
    });

    check('that ends is over on the server too when the last word before that comes late', (ctx) async {
      ctx.reportTime = const Duration(milliseconds: 40);
      await ctx.cast();
      await ctx.play(['a'], from: minute * 39);
      await ctx.time.pass(minute * 2);

      expect(ctx.places['a'], minute * 40);
      expect(ctx.isListed(), isFalse);
    });

    check('that somebody stops there is no trouble, and is not followed by the next', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b']);

      unawaited(ctx.page.press('Stop'));
      await ctx.time.pass(second * 5);
      expect(ctx.remote.item, isNull);
      await ctx.time.pass(minute);

      expect(ctx.news.last, 'ready');
      expect(ctx.told, ['PlayNow']);
      expect(ctx.page.isOn, isFalse);
    });

    for (final (what, prepare) in <(String, Future<void> Function(CastContext ctx))>[
      (
        'the page has not heard every word',
        (ctx) async {
          ctx.newPage = () => ctx.makePage(deaf: 1);
          await ctx.cast();
          await ctx.play(['a'], wait: second * 12);
        },
      ),
      (
        'the page did not get it at first',
        (ctx) async {
          await ctx.cast();
          ctx.isStreamless = true;
          await ctx.play(['a'], wait: second * 12);
          ctx.isStreamless = false;
        },
      ),
    ]) {
      check('that stops right away is a trouble at once, also when $what', (ctx) async {
        await prepare(ctx);
        ctx
          ..page.stopsAtOnce = true
          ..news.clear();

        await ctx.play(['a']);

        expect(ctx.news.last, 'stopped!');
      });
    }

    check('gives way to the one asked for after it', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], wait: Duration.zero);
      await ctx.play(['b']);

      expect(ctx.page.itemId, 'b');
      expect(ctx.remote.item!.id, 'b');
      expect(ctx.told.last, 'PlayNow');
      expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
    });

    check('that is stopped on its way is stopped when it comes', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], wait: const Duration(milliseconds: 100));

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second * 10);

      expect(ctx.told.first, 'PlayNow');
      expect(ctx.told.skip(1), everyElement('Stop'));
      expect(ctx.page.isOn, isFalse);
      expect(ctx.remote.item, isNull);
      expect(ctx.last!.step, CastStep.ready);
    });

    group('and is converted on the server', () {
      Future<void> load(CastContext ctx) async {
        ctx.newPage = () => ctx.makePage(takes: (_) => second * 40);
        await ctx.cast();
        await ctx.play(['a'], wait: second * 5);
        expect(ctx.conversions, {'run-1'});
        ctx.newPage = ctx.makePage;
      }

      check('is not when the player gives it up', (ctx) async {
        await load(ctx);

        ctx.page.change('IDLE', reason: 'ERROR');
        await ctx.time.pass(second);

        expect(ctx.news.last, 'gaveUp!');
        expect(ctx.conversions, isEmpty);
      });

      check('is not when somebody ends the page', (ctx) async {
        await load(ctx);

        ctx.device.leavePage();
        await ctx.time.pass(second);

        expect(ctx.news.last, 'gone!');
        expect(ctx.conversions, isEmpty);
      });

      for (final (where, device) in [('there', den), ('on another device', kitchen)]) {
        check('ends without the one that somebody begins with it $where', (ctx) async {
          await load(ctx);

          unawaited(ctx.remote.stop());
          await ctx.time.settle();
          device == den ? null : unawaited(ctx.choose(device));
          await ctx.time.pass(Duration(milliseconds: device == den ? 0 : 2500));
          await ctx.play(['a'], wait: second * 20);

          expect((ctx.page.itemId, ctx.page.state), ('a', 'PLAYING'));
          expect(ctx.conversions, {'run-2'});
          expect(
            ctx.server.to('/Videos/ActiveEncodings').map((request) => request.uri.queryParameters['playSessionId']),
            everyElement('run-1'),
          );
        });
      }
    });

    check('that is stopped while it loads is gone from the screen at once', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => second * 40);
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5, wait: second * 5);
      expect(ctx.page.isLoading, isTrue);

      unawaited(ctx.remote.stop());
      await ctx.time.pass(const Duration(milliseconds: 150));

      expect(ctx.device.page, isNull);
      expect(ctx.remote.item, isNull);
      expect(ctx.last!.step, CastStep.ready);
      // The server never heard of it, and keeps the place that it has.
      expect(ctx.places, isEmpty);
      expect(ctx.conversions, isEmpty);

      ctx.newPage = ctx.makePage;
      await ctx.play(['b'], wait: second * 6);
      expect(ctx.page.itemId, 'b');
      expect(ctx.last!.step, CastStep.ready);
    });

    check('that begins anew and is stopped while it loads keeps its place, and is over for the server', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 20, wait: second * 10);
      ctx.page.takes = (_) => second * 20;

      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(second * 3);
      expect(ctx.page.isLoading, isTrue);
      expect((ctx.places['a'], ctx.isListed()), (Duration.zero, true));
      unawaited(ctx.remote.stop());
      await ctx.time.pass(second);

      expect(ctx.places['a'], greaterThan(minute * 20 + second * 5));
      expect(ctx.isListed(), isFalse);
      ctx.sut.release();
      await ctx.time.pass(second);
      expect(ctx.ended, ['cast-token-1']);
    });

    check('after another keeps its place when a third is chosen while it loads', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.page.takes = (_) => second * 20;
      await ctx.play(['b'], from: minute * 30);
      expect((ctx.page.itemId, ctx.page.isLoading, ctx.places['b']), ('b', true, Duration.zero));

      await ctx.play(['c'], wait: second * 6);

      expect((ctx.page.itemId, ctx.page.state), ('c', 'PLAYING'));
      expect(ctx.places['b'], minute * 30);
      expect(ctx.stops, ['a', 'b']);
    });

    check('that comes while its page ends is over for the server, and keeps its place', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5, wait: Duration.zero);
      while (!ctx.page.isLoading) {
        await ctx.time.pass(const Duration(milliseconds: 10));
      }
      await ctx.time.pass(const Duration(milliseconds: 870));
      expect(ctx.page.isLoading, isTrue);

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second);

      expect(ctx.device.page, isNull);
      expect(ctx.isListed(), isFalse);
      expect(ctx.stops, ['a']);
      expect(ctx.places['a'], greaterThanOrEqualTo(minute * 5));
    });

    check('that the page does not stop ends with the page, and keeps its place', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5);
      ctx.page.deaf = 1;

      unawaited(ctx.remote.stop());
      await ctx.time.pass(castStopLimit - second);
      expect(ctx.device.page, isNotNull);
      await ctx.time.pass(second * 2);

      expect(ctx.device.page, isNull);
      expect(ctx.places['a'], greaterThan(minute * 5 + second * 4));
      expect(ctx.stops, ['a']);
    });

    check('that nobody can send there leaves the last one on', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      await ctx.player.play(BaseItemDto(newFilm('b', type: 'TvChannel')));
      await ctx.time.pass(second);

      expect(ctx.news.last, 'ready');
      expect(ctx.news, contains('live!'));
      expect(ctx.remote.item!.id, 'a');
      expect(ctx.told, ['PlayNow']);
    });
  });

  group('other tracks', () {
    check('are shown at once, and begin where the film is', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], start: 1, from: minute * 5);
      await ctx.time.pass(second * 10);

      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.settle();
      expect(ctx.remote.tracks.audioIndex, 2);
      expect(ctx.remote.isPlaying, isTrue);

      await ctx.time.pass(second * 4);
      expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow']);
      expect(ctx.lastOptions, containsPair('mediaSourceId', 'b'));
      expect(ctx.lastOptions, containsPair('audioStreamIndex', 2));
      expect(ctx.lastOptions, containsPair('subtitleStreamIndex', -1));
      expect(ctx.lastOptions, containsPair('startIndex', 1));
      final from = (ctx.lastOptions['startPositionTicks']! as int).ticks;
      expect(from, greaterThan(minute * 5 + second * 9));
      expect(from, lessThan(minute * 5 + second * 13));
      expect(ctx.page.stream!.audio, 2);
      expect(ctx.remote.tracks.audioIndex, 2);
      expect(ctx.remote.queue.value.index, 1);
      expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
    });

    check('keep each other', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], tracks: const TrackChoice(sourceId: 'a', audioIndex: 2));

      unawaited(ctx.remote.selectSubtitle(3));
      await ctx.time.pass(second * 4);
      expect((ctx.page.stream!.audio, ctx.page.stream!.subtitle), (2, 3));

      unawaited(ctx.remote.selectSubtitle(null));
      await ctx.time.pass(second * 4);
      expect((ctx.page.stream!.audio, ctx.page.stream!.subtitle), (2, -1));
    });

    check('chosen right after a jump begin where that went', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.page.jumpTime = second * 10;

      unawaited(ctx.remote.seekTo(minute * 20));
      await ctx.time.pass(second * 5);
      expect(ctx.remote.position, minute * 20);
      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(second * 4);

      expect(ctx.lastOptions['startPositionTicks'], (minute * 20).inTicks);
      expect(ctx.page.place, greaterThanOrEqualTo(20 * 60));
    });

    check('chosen right after each other count both', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(const Duration(milliseconds: 200));
      unawaited(ctx.remote.selectSubtitle(3));
      await ctx.time.pass(second * 5);

      expect((ctx.page.stream!.audio, ctx.page.stream!.subtitle), (2, 3));
      expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow', 'PlayNow']);
    });

    check('of a film that still loads are there as soon as with another film', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => second * 40);
      await ctx.cast();
      await ctx.play(['a'], from: minute, wait: second * 5);
      ctx.newPage = ctx.makePage;

      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(second * 5);

      expect((ctx.page.state, ctx.page.stream!.audio), ('PLAYING', 2));
      expect(ctx.page.place, inInclusiveRange(60, 65));
    });
  });

  group('the page', () {
    for (final millis in [0, 900, 2500]) {
      check('shows the next film uncovered when the server hears of the last after $millis ms', (ctx) async {
        ctx.reportTime = Duration(milliseconds: millis);
        await ctx.cast();
        await ctx.play(['a']);
        await ctx.time.pass(second * 5);

        unawaited(ctx.remote.selectAudio(2));
        await ctx.time.pass(Duration(milliseconds: millis));
        expect(ctx.told, ['PlayNow', 'Stop']);
        await ctx.time.pass(const Duration(milliseconds: 300));
        expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow']);
        await ctx.time.pass(second * 5);

        expect(ctx.page.stream!.audio, 2);
        expect(ctx.page.isCovered, isFalse);
      });
    }

    for (final (what, endLoading) in <(String, Future<void> Function(CastContext ctx))>[
      ('did not come', (ctx) => ctx.time.pass(second * 40)),
      ('was stopped with the remote of the TV', (ctx) => ctx.page.press('Stop')),
    ]) {
      for (final millis in [100, 600, 1200]) {
        check('shows the next film uncovered $millis ms after one that $what', (ctx) async {
          await ctx.cast();
          ctx.page.takes = (_) => what == 'did not come' ? minute : second * 5;
          await ctx.play(['e1'], from: minute * 5, wait: second * 2);
          await endLoading(ctx);
          while (ctx.last!.trouble != CastTrouble.gaveUp) {
            await ctx.time.pass(const Duration(milliseconds: 10));
          }
          ctx.page.takes = (_) => second;

          await ctx.time.pass(Duration(milliseconds: millis));
          await ctx.play(['b'], wait: second * 8);

          expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
          expect(ctx.page.isCovered, isFalse);
        });
      }
    }

    check('gets the next film at once when the one that did not come is long over', (ctx) async {
      await ctx.cast();
      ctx.page.takes = (_) => minute;
      await ctx.play(['e1'], wait: second * 50);
      expect(ctx.last!.trouble, CastTrouble.gaveUp);

      await ctx.play(['b'], wait: const Duration(milliseconds: 100));

      expect(ctx.told, ['PlayNow', 'PlayNow']);
    });

    for (final (what, answer) in <(String, Object)>[
      ('says nothing', Completer<Object?>()),
      ('is busy', const ServerUnreachable('busy')),
    ]) {
      check('gets the next film after a limit when the server $what', (ctx) async {
        await ctx.cast();
        await ctx.play(['a']);
        ctx.server.answers['GET /Sessions'] = answer;

        unawaited(ctx.remote.selectAudio(2));
        await ctx.time.pass(castStopLimit - const Duration(milliseconds: 100));
        expect(ctx.told, ['PlayNow', 'Stop']);
        await ctx.time.pass(second);

        expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow']);
      });
    }

    check('leaves no text on that was switched off, or changed for pictures', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], tracks: const TrackChoice(sourceId: 'a', subtitleIndex: 3));
      expect(ctx.page.texts, [3]);

      unawaited(ctx.remote.selectSubtitle(null));
      await ctx.time.pass(second * 4);
      expect(ctx.page.texts, isEmpty);

      unawaited(ctx.remote.selectSubtitle(3));
      await ctx.time.pass(second * 4);
      expect(ctx.page.texts, [3]);

      unawaited(ctx.remote.selectSubtitle(4));
      await ctx.time.pass(second * 4);
      expect(ctx.page.texts, isEmpty);
    });

    check('leaves no text on after a title that ended by itself', (ctx) async {
      await ctx.cast();
      await ctx.play(
        ['a', 'b'],
        from: minute * 40 - second * 5,
        tracks: const TrackChoice(sourceId: 'a', subtitleIndex: 3),
      );
      expect(ctx.page.itemId, 'a');
      expect(ctx.page.texts, [3]);

      await ctx.time.pass(second * 10);

      expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
      expect(ctx.page.texts, isEmpty);
    });

    for (final (what, wanted) in [('off', null), ('pictures', 4)]) {
      check('shows no text to whoever chose $what and left before the film came', (ctx) async {
        ctx.newPage = () => ctx.makePage(takes: (_) => second * 5);
        await ctx.cast();
        await ctx.play(
          ['a'],
          tracks: const TrackChoice(sourceId: 'a', subtitleIndex: 3),
          wait: second * 12,
        );
        expect(ctx.page.texts, [3]);

        unawaited(ctx.remote.selectSubtitle(wanted));
        await ctx.time.pass(const Duration(milliseconds: 300));
        ctx.sut.release();
        await ctx.time.pass(second * 12);

        expect((ctx.page.itemId, ctx.page.state), ('a', 'PLAYING'));
        expect(ctx.page.texts, isEmpty);
      });
    }

    check('keeps the text that somebody else has chosen there', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);
      ctx.page.texts = [3];

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second * 4);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.page.texts, [3]);
    });

    check('that writes a place which the server does not take has it told by us', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5);
      await ctx.time.pass(second * 5);
      ctx.page.isBroken = true;

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second);

      expect(ctx.places['a'], greaterThan(minute * 5 + second * 6));
      expect(ctx.stops, ['a']);
      expect(ctx.isListed(), isFalse);
      expect(ctx.conversions, isEmpty);
    });

    check('has it told also when nothing of the name of the device is left for the server', (ctx) async {
      const greek = (id: 'den', name: 'Σαλόνι', model: '', address: '192.168.1.7', port: 8009, hasPicture: true);
      await ctx.cast(greek);
      await ctx.play(['song1']);
      ctx.page.isBroken = true;
      expect(ctx.isListed(greek), isTrue);

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second * 2);

      expect(ctx.stops, ['song1']);
      expect(ctx.isListed(greek), isFalse);
    });

    check('has only its own stop told while the kitchen has the same title on', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5);
      ctx.playInKitchen('a', at: minute * 20);
      ctx.page.isBroken = true;

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second * 5);

      expect((ctx.isListed(), ctx.isListed(kitchen)), (false, true));
    });

    check('that tells the server itself has it told by nobody else', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5);
      await ctx.time.pass(second * 5);

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second * 5);

      expect(ctx.stops, ['a']);
      expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);
    });

    check('stops a film that waits for the network when somebody comes back, at its place', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5, wait: second * 15);
      ctx.sut.release();
      await ctx.time.pass(second);
      ctx.page.change('BUFFERING');

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.position, greaterThan(minute * 5 + second * 10));
      unawaited(ctx.remote.stop());
      await ctx.time.pass(second);

      expect(ctx.places['a'], greaterThan(minute * 5 + second * 10));
      expect(ctx.stops, ['a']);
      expect(ctx.isListed(), isFalse);
      expect(ctx.pages, hasLength(1));
    });

    check('that writes such a place goes on with other tracks as well', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 5);
      ctx.page.isBroken = true;

      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(second * 5);

      expect(ctx.page.stream!.audio, 2);
      expect(ctx.page.place, greaterThan(5 * 60));
      expect(ctx.isListed(), isTrue);
      expect(ctx.conversions, hasLength(1));
    });

    check('says that it plays while a jump waits for the server, and the place stands', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.page.jumpTime = second * 9;

      unawaited(ctx.remote.seekTo(minute * 20));
      await ctx.time.pass(second * 8);
      expect(ctx.page.state, 'PLAYING');
      expect(ctx.remote.position, minute * 20);

      await ctx.time.pass(second * 3);
      expect(ctx.remote.position, greaterThan(minute * 20 + second));
      expect(ctx.remote.position, lessThan(minute * 20 + second * 3));
    });

    check('goes from song to song by itself, also from one that is still on its way', (ctx) async {
      await ctx.cast();
      await ctx.play(['song1', 'song2', 'song3']);

      unawaited(ctx.remote.jumpTo(1));
      await ctx.time.pass(const Duration(milliseconds: 1100));
      unawaited(ctx.remote.jumpTo(0));
      await ctx.time.pass(second * 4);
      expect(ctx.page.itemId, 'song1');
      expect(ctx.pages, hasLength(1));

      unawaited(ctx.remote.jumpTo(1));
      await ctx.time.pass(const Duration(milliseconds: 1100));
      unawaited(ctx.remote.jumpTo(2));
      await ctx.time.pass(second * 6);
      expect(ctx.page.itemId, 'song3');
      expect(ctx.page.isCovered, isFalse);
    });
  });

  group('the queue', () {
    check('goes on by itself', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c'], from: minute * 39);
      await ctx.time.pass(minute + second * 5);

      expect(ctx.remote.item!.id, 'b');
      expect(ctx.remote.queue.value.index, 1);
      expect(ctx.remote.position, lessThan(second * 10));
      expect(ctx.told, ['PlayNow']);
      expect(ctx.news.last, 'ready');
    });

    check('knows which of two is on that are the same', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'a'], from: minute * 39);
      await ctx.time.pass(minute * 41 + second * 10);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.remote.queue.value.index, 2);
    });

    check('shows the next one at once', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c']);

      unawaited(ctx.remote.next());
      await ctx.time.settle();
      expect(ctx.remote.item!.id, 'b');
      expect(ctx.remote.position, Duration.zero);

      await ctx.time.pass(second * 4);
      expect(ctx.page.itemId, 'b');
      expect(ctx.told, ['PlayNow', 'NextTrack']);
      expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);

      unawaited(ctx.remote.previous());
      await ctx.time.pass(second * 4);
      expect(ctx.page.itemId, 'a');
      expect(ctx.remote.queue.value.index, 0);
    });

    check('takes two steps when somebody presses twice', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c']);

      unawaited(ctx.remote.next());
      await ctx.time.pass(const Duration(milliseconds: 100));
      unawaited(ctx.remote.next());
      await ctx.time.pass(second * 5);

      expect(ctx.page.itemId, 'c');
      expect(ctx.remote.queue.value.index, 2);
    });

    for (final millis in [300, 700]) {
      check('ends a title once for the server when somebody presses twice within $millis ms', (ctx) async {
        await ctx.cast();
        await ctx.play(['a', 'b', 'c', 'd']);

        unawaited(ctx.remote.next());
        await ctx.time.pass(Duration(milliseconds: millis));
        unawaited(ctx.remote.next());
        await ctx.time.pass(second * 6);

        expect(ctx.page.itemId, 'c');
        expect(ctx.stops, ['a']);
        expect(ctx.conversions, isNot(contains('run-1')));
      });
    }

    check('goes on from a film that still loads without waiting for it', (ctx) async {
      await ctx.cast();
      ctx.page.takes = (_) => second * 20;
      await ctx.play(['a', 'b', 'c'], wait: second * 3);
      expect((ctx.page.itemId, ctx.page.isLoading), ('a', true));

      unawaited(ctx.remote.next());
      await ctx.time.pass(second * 6);

      expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
      expect(ctx.remote.queue.value.index, 1);
    });

    check('jumps with everything sent once more', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c']);

      unawaited(ctx.remote.jumpTo(2));
      await ctx.time.pass(second * 4);

      expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow']);
      expect(ctx.lastOptions['startIndex'], 2);
      expect(ctx.page.itemId, 'c');
    });

    check('takes more at its end', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 39);

      await ctx.remote.add([BaseItemDto(newFilm('b'))], isNext: true);
      await ctx.time.pass(second);
      expect(ctx.remote.queue.value.items.map((item) => item.name), ['Film a', 'Film b']);

      await ctx.time.pass(minute * 2);
      expect(ctx.remote.item!.id, 'b');
      expect(ctx.told, ['PlayNow', 'PlayLast']);
    });

    check('has no place in its middle, and says so', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b']);

      await ctx.remote.add([BaseItemDto(newFilm('c'))], isNext: true);
      await ctx.time.settle();

      expect(ctx.news, contains('impossible!'));
      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.queue.value.items, hasLength(2));
    });

    check('shows the next one as soon as the last is over', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], from: minute * 39);
      while (ctx.page.reason != 'FINISHED') {
        await ctx.time.pass(const Duration(milliseconds: 10));
      }

      expect(ctx.remote.item!.id, 'b');
      expect(ctx.remote.queue.value.index, 1);
      expect(ctx.remote.position, Duration.zero);
      await ctx.time.pass(second * 4);
      expect(ctx.page.itemId, 'b');
      expect(ctx.told, ['PlayNow']);
      expect(ctx.news.last, 'ready');
    });

    check('is over with its last title, also for whoever came back while that was on twice', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'a'], start: 2, from: minute * 39);
      ctx.sut.release();
      await ctx.time.pass(second);
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.item!.id, 'a');

      await ctx.time.pass(minute * 2);

      expect(ctx.page.isOn, isFalse);
      expect(ctx.remote.item, isNull);
      expect(ctx.told, ['PlayNow', 'Identify']);
      expect(ctx.news.last, 'ready');
    });

    check('goes one further when somebody presses that between two of them', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c'], from: minute * 39);
      while (ctx.page.reason != 'FINISHED') {
        await ctx.time.pass(const Duration(milliseconds: 10));
      }

      unawaited(ctx.remote.next());
      await ctx.time.pass(second * 8);

      expect((ctx.page.itemId, ctx.page.state), ('c', 'PLAYING'));
      expect(ctx.remote.queue.value.index, 2);
      expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
    });

    check('stopped between two of them does not go on', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], from: minute * 39);
      while (ctx.page.reason != 'FINISHED') {
        await ctx.time.pass(const Duration(milliseconds: 10));
      }

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second * 10);

      expect(ctx.page.isOn, isFalse);
      expect(ctx.remote.item, isNull);
      expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
    });

    check('says when the page does not get the next one, which can go on here', (ctx) async {
      await ctx.cast();
      await ctx.play(['e1', 'e2'], from: minute * 39);
      ctx.isStreamless = true;
      await ctx.time.pass(minute + second * 5);

      expect(ctx.news.last, 'outOfReach!');
      expect(ctx.news.where((said) => said.endsWith('!')), hasLength(1));

      await ctx.time.pass(second * 10);
      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(second);
      expect(ctx.playing.playing, 'e2');
    });

    check('says so within half a minute when the page says nothing of the next one', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], from: minute * 39);
      ctx.answerTime = minute * 10;
      await ctx.time.pass(minute + second * 30);

      expect(ctx.news.last, 'outOfReach!');
    });

    check('that is too long for one message goes there around what is on', (ctx) async {
      List<String> ids(int from, int count) => [for (var i = from; i < from + count; i++) '$i'.padLeft(32, '0')];
      await ctx.cast();
      await ctx.play(ids(0, remoteQueueLimit), start: 100);
      for (var times = 1; times <= 5; times++) {
        unawaited(
          ctx.remote.add([
            for (final id in ids(times * remoteQueueLimit, remoteQueueLimit)) BaseItemDto(newFilm(id)),
          ], isNext: false),
        );
        await ctx.time.pass(second);
      }
      expect(ctx.remote.queue.value.items, hasLength(6 * remoteQueueLimit));

      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(second * 5);

      expect(ctx.page.itemId, ids(100, 1).single);
      expect(ctx.page.stream!.audio, 2);
      expect(ctx.last!.step, CastStep.ready);
      expect(ctx.remote.queue.value.items, hasLength(castQueueLimit));
      expect(ctx.remote.queue.value.items[ctx.remote.queue.value.index].id, ctx.page.itemId);
    });

    check('may go on with what only the page knows', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 39);
      await ctx.page.addItself(newFilm('c'));
      await ctx.time.pass(minute * 2);

      expect(ctx.remote.item!.id, 'c');
      expect(ctx.remote.item!.name, 'Film c');
      expect(ctx.remote.queue.value.items, hasLength(1));
    });
  });

  group('the buttons', () {
    check('pause, go on and jump to a whole second', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      unawaited(ctx.remote.pause());
      await ctx.time.pass(second);
      expect(ctx.page.state, 'PAUSED');
      final place = ctx.remote.position;
      await ctx.time.pass(minute);
      expect(ctx.remote.position, place);

      unawaited(ctx.remote.seekTo(const Duration(minutes: 20, milliseconds: 700)));
      await ctx.time.pass(second);
      expect(ctx.lastOptions, {'position': 1200});
      expect(ctx.remote.position, greaterThanOrEqualTo(minute * 20));

      unawaited(ctx.remote.unpause());
      await ctx.time.pass(second * 10);
      expect(ctx.remote.position, greaterThan(minute * 20 + second * 9));
      expect(ctx.told, ['PlayNow', 'Pause', 'Seek', 'Unpause']);
    });

    check('show where it is when a jump goes nowhere', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.page.deaf = 1;

      unawaited(ctx.remote.seekTo(minute * 20));
      await ctx.time.pass(second * 10);

      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.position, lessThan(second * 20));
    });

    check('jump before the film is there', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], wait: const Duration(milliseconds: 100));

      unawaited(ctx.remote.seekTo(minute * 7));
      await ctx.time.pass(second * 5);

      expect(ctx.remote.position, greaterThanOrEqualTo(minute * 7));
      expect(ctx.page.place, greaterThanOrEqualTo(7 * 60));
    });

    group('pressed before the page has done the last', () {
      Future<void> expectFine(CastContext ctx, String id, {Duration? from, int audio = 1, int subtitle = -1}) async {
        await ctx.time.pass(second * 8);

        expect(ctx.news.where((said) => said.endsWith('!')), isEmpty);
        expect(ctx.last!.step, CastStep.ready);
        expect((ctx.page.itemId, ctx.page.state), (id, 'PLAYING'));
        expect((ctx.page.stream!.audio, ctx.page.stream!.subtitle), (audio, subtitle));
        expect(ctx.page.place, greaterThanOrEqualTo((from ?? Duration.zero).inSeconds));
        expect(ctx.remote.item!.id, id);
      }

      for (final millis in [100, 300, 500, 700, 900, 1100, 1700]) {
        final pause = Duration(milliseconds: millis);

        check('jump $millis ms after the next title', (ctx) async {
          await ctx.cast();
          await ctx.play(['a', 'b']);
          unawaited(ctx.remote.next());
          await ctx.time.pass(pause);

          unawaited(ctx.remote.seekTo(minute * 7));

          await expectFine(ctx, 'b', from: minute * 7);
          // The page hears nothing before the film is there.
          expect(ctx.told.skip(2), ['PlayNow', millis < 1500 ? 'PlayNow' : 'Seek']);
        });

        check('choose subtitles $millis ms after the next title', (ctx) async {
          await ctx.cast();
          await ctx.play(['a', 'b']);
          unawaited(ctx.remote.next());
          await ctx.time.pass(pause);

          unawaited(ctx.remote.selectSubtitle(3));

          await expectFine(ctx, 'b', subtitle: 3);
        });

        for (final answer in [150, 400]) {
          check('jump $millis ms after a film that a server needs $answer ms for', (ctx) async {
            ctx.answerTime = Duration(milliseconds: answer);
            await ctx.cast();
            await ctx.play(['a'], wait: pause);

            unawaited(ctx.remote.seekTo(minute * 7));

            await expectFine(ctx, 'a', from: minute * 7);
          });

          check('choose subtitles ${millis + 1000} ms after a sound that a server needs $answer ms for', (ctx) async {
            ctx.answerTime = Duration(milliseconds: answer);
            await ctx.cast();
            await ctx.play(['a']);
            unawaited(ctx.remote.selectAudio(2));
            await ctx.time.pass(pause + second);

            unawaited(ctx.remote.selectSubtitle(3));

            await expectFine(ctx, 'a', audio: 2, subtitle: 3);
          });
        }

        check('stop $millis ms after the next title and a jump in it', (ctx) async {
          await ctx.cast();
          await ctx.play(['a', 'b']);
          unawaited(ctx.remote.next());
          await ctx.time.pass(const Duration(milliseconds: 100));
          unawaited(ctx.remote.seekTo(minute * 7));
          await ctx.time.pass(pause);

          unawaited(ctx.remote.stop());
          await ctx.time.pass(second * 10);

          expect(ctx.page.isOn, isFalse);
          expect(ctx.remote.item, isNull);
          expect(ctx.news.last, 'ready');
        });

        check('play the same $millis ms after it was stopped on its way', (ctx) async {
          await ctx.cast();
          await ctx.play(['a'], wait: const Duration(milliseconds: 100));
          unawaited(ctx.remote.stop());
          await ctx.time.pass(pause);

          await ctx.play(['a'], from: minute * 5, wait: Duration.zero);

          await expectFine(ctx, 'a', from: minute * 5);
        });
      }
    });

    check('are those that the page has', (ctx) async {
      await ctx.cast();

      expect(ctx.remote.session.value.supportedCommands, [
        GeneralCommandType.setVolume,
        GeneralCommandType.mute,
        GeneralCommandType.unmute,
        GeneralCommandType.setAudioStreamIndex,
        GeneralCommandType.setSubtitleStreamIndex,
      ]);
      await ctx.remote.press(RemoteButton.up);
      expect(ctx.news.last, 'impossible!');
      expect(ctx.told, isEmpty);
    });
  });

  group('the volume', () {
    check('is that of the device, whoever changes it', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      expect(ctx.remote.playState.volumeLevel, 50);

      ctx.device.turn(0.2);
      await ctx.time.pass(second);
      expect(ctx.remote.playState.volumeLevel, 20);

      unawaited(ctx.remote.changeVolume(5));
      await ctx.time.pass(second);
      expect(ctx.device.level, 0.25);
      expect(ctx.remote.playState.volumeLevel, 25);
    });

    check('comes back out of silence', (ctx) async {
      await ctx.cast();
      unawaited(ctx.remote.toggleMute());
      await ctx.time.pass(second);
      expect(ctx.device.isMuted, isTrue);
      expect(ctx.remote.playState.isMuted, isTrue);

      ctx.device.staysMuted = true;
      unawaited(ctx.remote.changeVolume(5));
      await ctx.time.pass(second);

      expect(ctx.device.isMuted, isFalse);
    });
  });

  group('a line that is cut', () {
    check('comes back by itself, and nothing begins anew', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], from: minute * 39);
      final position = ctx.remote.position;

      ctx.device.cutLines();
      await ctx.time.pass(second);

      expect(ctx.remote.position, position + second);
      expect(ctx.news.sublist(ctx.news.length - 2), ['connecting', 'ready']);
      expect(ctx.told, ['PlayNow', 'Identify']);
      expect(ctx.device.lines, 1);
      await ctx.time.pass(minute);
      expect(ctx.remote.item!.id, 'b');
    });

    check('while a film is on its way leaves that in sight', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => second * 8);
      await ctx.cast();
      await ctx.play(['a'], wait: second * 2);
      ctx.device.cutLines();
      await ctx.time.pass(second * 5);
      expect(ctx.last!.step, CastStep.starting);
      expect(ctx.told, ['PlayNow']);

      await ctx.time.pass(second * 5);

      expect(ctx.told, ['PlayNow', 'Identify']);
      expect(ctx.page.isCovered, isFalse);
      expect(ctx.remote.isPlaying, isTrue);
    });

    check('while a film loads, and is back while that waits for the network, still stops it at its place', (ctx) async {
      await ctx.cast();
      ctx.page.takes = (_) => second * 4;
      await ctx.play(['a'], from: minute * 5, wait: second * 2);
      ctx.device
        ..isAway = true
        ..cutLines();
      await ctx.time.pass(second * 8);
      ctx.page.change('BUFFERING');
      ctx.device.isAway = false;
      await ctx.time.pass(second * 3);
      expect(ctx.last!.step, CastStep.starting);

      unawaited(ctx.remote.stop());
      await ctx.time.pass(second);

      expect(ctx.places['a'], greaterThan(minute * 5 + second * 3));
      expect(ctx.stops, ['a']);
      expect(ctx.pages, hasLength(1));
    });

    check('is not made without a break when the device hangs up each time', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      final before = ctx.lines;

      for (var times = 0; times < 100; times++) {
        ctx.device.cutLines();
        await ctx.time.pass(const Duration(milliseconds: 100));
      }

      expect(ctx.lines - before, inInclusiveRange(4, 6));
    });

    check('keeps what is asked for meanwhile', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.device
        ..isAway = true
        ..cutLines();
      await ctx.time.pass(second);
      ctx.device.isAway = false;

      unawaited(ctx.remote.pause());
      await ctx.time.pass(second * 4);

      expect(ctx.page.state, 'PAUSED');
      expect(ctx.remote.isPlaying, isFalse);
    });

    check('comes back after words that nobody can read', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      ctx.device.bring([0, 1, 0, 1, ...List.filled(65 * 1024, 7)]);
      await ctx.time.pass(second * 4);

      expect(ctx.last!.step, CastStep.ready);
      expect(ctx.remote.isPlaying, isTrue);
    });

    check('that does not come back lets go, and the film is kept', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.device
        ..isAway = true
        ..cutLines();
      await ctx.time.pass(second * 30);

      expect(ctx.news.last, 'gone!');
      expect(ctx.sut.current.value, isNull);
      expect(ctx.notices, isEmpty);
      expect(ctx.tokens, contains('cast-token-1'));

      ctx.device.isAway = false;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.item!.id, 'a');
    });

    check('tells nothing to another device that has its address now', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.finding = ProofFinding.forged;
      ctx.device.cutLines();
      await ctx.time.pass(second * 30);

      expect(ctx.questions, 0);
      expect(ctx.told, ['PlayNow']);
      expect(ctx.news.last, 'gone!');
    });

    check('does not keep them from watching here', (ctx) async {
      await ctx.cast();
      await ctx.play(['e1']);
      ctx.device
        ..isAway = true
        ..cutLines();
      await ctx.time.settle();

      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(castStopLimit + second);

      expect(ctx.playing.playing, 'e1');
      await ctx.time.pass(minute);
      expect(ctx.tokens, contains('cast-token-1'));
    });
  });

  group('somebody who uses the device', () {
    check('for something else ends it, and the sign-in', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      ctx.device.leavePage();
      await ctx.time.pass(second * 10);

      expect(ctx.news.last, 'gone!');
      expect(ctx.sut.current.value, isNull);
      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.device.lines, 0);
    });

    check('leaves no question to the page open', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      final link = await ctx.casts.rejoin();
      ctx.device.isStuck = true;

      var isOver = false;
      link!.look().then<void>((_) {}, onError: (_) {}).whenComplete(() => isOver = true).ignore();
      ctx.device.leavePage();
      await ctx.time.settle();

      expect(isOver, isTrue);
    });

    check('while nothing is on changes nothing, and the next film brings the page back', (ctx) async {
      await ctx.cast();
      ctx.device.leavePage();
      await ctx.time.pass(second);
      expect(ctx.last!.step, CastStep.ready);

      await ctx.play(['a'], wait: second * 6);

      expect(ctx.remote.isPlaying, isTrue);
      expect(ctx.page.itemId, 'a');
    });

    /// Returns what ends their line, as nobody else does.
    Future<void Function()> playTheirs(CastContext ctx) async {
      final other = CastDevice(ctx.device.connect());
      final launched = other.launch(jellyfinCastPage);
      await ctx.time.pass(second * 3);
      final theirs = await launched;
      ctx.tokens.add('theirs');
      other.line.say(
        jellyfinNamespace,
        to: theirs.address,
        words:
            CastSender(
              server: Uri.parse('http://192.168.1.2'),
              serverId: 's1',
              userId: 'u2',
              token: 'theirs',
              device: 'Den',
              deviceId: 'RGVu',
              bitrate: castBitrate,
            ).write(CastCommand.play, {
              'items': [
                {'Id': 'c'},
              ],
            }),
      );
      await ctx.time.pass(second * 4);
      return other.line.cut;
    }

    check('with the same page keeps their film until something is sent there', (ctx) async {
      final hangUp = await playTheirs(ctx);
      expect(ctx.page.itemId, 'c');

      await ctx.cast();
      expect(ctx.remote.item, isNull);
      expect(ctx.told, ['PlayNow']);
      ctx.sut.release();
      await ctx.time.pass(second);
      expect(ctx.page.itemId, 'c');
      expect(ctx.ended, ['cast-token-1']);

      await ctx.cast();
      await ctx.play(['a'], wait: const Duration(milliseconds: 1500));
      expect(ctx.told, ['PlayNow', 'PlayNow']);
      await ctx.time.pass(second * 3);
      expect(ctx.page.itemId, 'a');
      expect(ctx.page.isCovered, isFalse);
      hangUp();
    });

    check('keeps a film that is on its way there when somebody here only looks', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => second * 20);
      final hangUp = await playTheirs(ctx);
      await ctx.cast();
      ctx.sut.release();
      await ctx.time.pass(second * 20);

      expect((ctx.pages.length, ctx.page.state), (1, 'PLAYING'));
      expect(ctx.ended, ['cast-token-1']);
      hangUp();
    });

    check('with a film on its way there gives way to what is sent there', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => second * 40);
      final hangUp = await playTheirs(ctx);
      expect(ctx.page.isLoading, isTrue);

      ctx.newPage = ctx.makePage;
      await ctx.cast();
      await ctx.play(['a'], wait: second * 5);

      expect((ctx.page.itemId, ctx.page.state), ('a', 'PLAYING'));
      expect(ctx.told, ['PlayNow', 'PlayNow']);
      expect(ctx.server.to('/Videos/ActiveEncodings'), isEmpty);
      hangUp();
    });
  });
}
