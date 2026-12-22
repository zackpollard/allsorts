import 'package:client/constants.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

const channelUp = LogicalKeyboardKey.channelUp;

void main() {
  /// A server that has the channel watched last in the first place.
  LiveTvServer newRecentServer(WidgetTester tester) {
    final watched = <int>[];
    late final LiveTvServer server;
    return server = LiveTvServer(
      tester,
      answers: {
        'GET /DisplayPreferences/usersettings': {
          'CustomPrefs': {'livetv-channelorder': 'DatePlayed'},
        },
        'GET /LiveTv/Channels': (ApiRequest _) => newPage([
          for (final number in {...watched.reversed, for (var i = 1; i <= server.channels; i++) i}) newChannel(number),
        ]),
        'POST /Sessions/Playing': (ApiRequest request) {
          watched.add(int.parse('${(request.body! as Map<String, Object?>)['ItemId']}'.substring(1)));
        },
      },
    );
  }

  testWidgets('the channel keys get past the first two in the order of what was watched last', (tester) async {
    final ctx = await newRecentServer(tester).open();
    await ctx.press([select]);
    await ctx.settle(controlsTimeout);
    final loads = ctx.server.to('/LiveTv/Channels').length;

    for (final expected in ['c2', 'c3', 'c4']) {
      await ctx.press([channelUp]);
      await ctx.settle(const Duration(seconds: 2));
      expect(ctx.session.watch.channel.value!.id, expected);
    }

    expect(ctx.server.to('/LiveTv/Channels'), hasLength(loads));
    await ctx.finish();
  });

  testWidgets('the list has the last one on top after leaving the video', (tester) async {
    final server = newRecentServer(tester);
    final ctx = await server.open();
    await ctx.press([down, down, select]);
    await ctx.settle(controlsTimeout * 1.5);

    server.context.socket.emit(SessionMessageType.userDataChanged, {
      'UserDataList': [
        {'ItemId': 'c3'},
      ],
    });
    await ctx.back();
    await ctx.settle(const Duration(seconds: 3));

    expect(ctx.session.guide.channels.value[0]!.id, 'c3');
    await ctx.finish();
  });
}
