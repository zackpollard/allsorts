import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'live_tv_context.dart';

void main() {
  final noon = DateTime.utc(2026, 5, 1, 12);
  final film = newProgramme('film', start: noon, end: DateTime.utc(2026, 5, 1, 14));

  group('load', () {
    test('asks once for the same stretch, for all channels together', () async {
      final ctx = LiveTvContext(
        answers: {
          'POST /LiveTv/Programs': {
            'Items': [film],
          },
        },
      );

      await Future.wait([
        ctx.guide.load(['c1', 'c2'], from: noon, to: noon),
        ctx.guide.load(['c1', 'c2'], from: noon, to: noon),
      ]);
      await ctx.guide.load(['c2'], from: noon, to: noon);

      final body = ctx.bodies('/LiveTv/Programs').single;
      expect(body['ChannelIds'], ['c1', 'c2']);
      expect(ctx.guide.cellAt('c1', noon).programme!.id, 'film');
      expect((ctx.guide.cellAt('c2', noon).programme, ctx.guide.cellAt('c2', noon).isLoaded), (null, true));
      expect(ctx.guide.cellAt('c3', noon).isLoaded, isFalse);
    });

    test('asks only for the channels that are missing', () async {
      final ctx = LiveTvContext();
      await ctx.guide.load(['c1'], from: noon, to: noon);

      await ctx.guide.load(['c1', 'c2'], from: noon, to: noon.add(guideBlock));

      expect(ctx.bodies('/LiveTv/Programs').skip(1).map((body) => body['ChannelIds']), [
        ['c2'],
        ['c1', 'c2'],
      ]);
    });

    test('waits a while after a failure', () async {
      final ctx = LiveTvContext(
        answers: {
          'POST /LiveTv/Programs': Sequence([
            const ServerUnreachable('down'),
            {
              'Items': [film],
            },
          ]),
        },
      );
      await ctx.guide.load(['c1'], from: noon, to: noon);
      await ctx.guide.load(['c1'], from: noon, to: noon);
      expect(ctx.bodies('/LiveTv/Programs'), hasLength(1));

      ctx.now = ctx.now.add(guideRetryDelay);
      await ctx.guide.load(['c1'], from: noon, to: noon);

      expect(ctx.guide.cellAt('c1', noon).programme!.id, 'film');
      expect(ctx.logger.errors, hasLength(1));
    });

    test('looks again after a while, and shows what it knew until then', () async {
      final answer = Completer<Object?>();
      final ctx = LiveTvContext(
        answers: {
          'POST /LiveTv/Programs': Sequence([
            {
              'Items': [film],
            },
            answer,
          ]),
        },
      );
      await ctx.guide.load(['c1'], from: noon, to: noon);

      ctx.now = ctx.now.add(guideLifetime);
      final again = ctx.guide.load(['c1'], from: noon, to: noon);
      expect(ctx.guide.cellAt('c1', noon).programme!.id, 'film');
      answer.complete({'Items': <Object>[]});
      await again;

      expect(ctx.guide.cellAt('c1', noon).programme, isNull);
    });

    test('asks again for an answer that was already old when it came', () async {
      final answer = Completer<Object?>();
      final ctx = LiveTvContext(
        answers: {
          'POST /LiveTv/Programs': Sequence([
            answer,
            {
              'Items': [
                {...film, 'TimerId': 't'},
              ],
            },
          ]),
        },
      );
      final first = ctx.guide.load(['c1'], from: noon, to: noon);
      ctx.liveTv.markChanged();
      answer.complete({
        'Items': [film],
      });
      await first;
      expect(ctx.guide.cellAt('c1', noon).programme!.timerId, isNull);

      await ctx.guide.load(['c1'], from: noon, to: noon);

      expect(ctx.guide.cellAt('c1', noon).programme!.timerId, 't');
    });

    test('forgets what was not used for longest', () async {
      final ctx = LiveTvContext();
      final channels = [for (var i = 0; i < guideBlockLimit; i++) 'x$i'];

      await ctx.guide.load(channels, from: noon, to: noon);
      await ctx.guide.load(['new'], from: noon, to: noon);

      expect(ctx.guide.cellAt('x0', noon).isLoaded, isFalse);
      expect(ctx.guide.cellAt('x1', noon).isLoaded, isTrue);
      expect(ctx.guide.cellAt('new', noon).isLoaded, isTrue);
    });
  });

  group('channels', () {
    test('are found on any page', () async {
      final ctx = LiveTvContext(channels: channelPageSize * 2 + 10);

      expect(await ctx.guide.indexOf('c${channelPageSize * 2 + 3}'), channelPageSize * 2 + 3);
      expect(await ctx.guide.indexOf('gone'), isNull);
    });

    test('are not searched further than the first page that fails', () async {
      final ctx = LiveTvContext(answers: {'GET /LiveTv/Channels': 500});

      expect(await ctx.guide.indexOf('c1'), isNull);
    });

    test('are listed anew when their order or the filter changes', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /DisplayPreferences/usersettings': {'CustomPrefs': <String, Object?>{}},
          'POST /DisplayPreferences/usersettings': 204,
        },
      );
      final first = ctx.guide.channels.value;

      ctx.liveTv.settings.hasFavoritesFirst.value = false;
      final second = ctx.guide.channels.value;
      ctx.guide.filter.value = ChannelFilter.favorites;

      expect({first, second, ctx.guide.channels.value}, hasLength(3));
    });

    test('are listed anew when they are old', () {
      final ctx = LiveTvContext();
      final first = ctx.guide.channels.value;

      ctx.guide.refreshChannels();
      expect(ctx.guide.channels.value, same(first));
      ctx.now = ctx.now.add(guideLifetime);
      ctx.guide.refreshChannels();

      expect(ctx.guide.channels.value, isNot(same(first)));
    });
  });
}
