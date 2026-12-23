import 'package:client/platform/platform.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _length = Duration(minutes: 5);

Map<String, Object?> _newTitle({required bool isMusic}) => {
  'Id': 'title',
  'Name': 'Night drive',
  'Type': isMusic ? 'Audio' : 'Movie',
  'MediaType': isMusic ? 'Audio' : 'Video',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': 'title',
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': [
        if (!isMusic) {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac'},
      ],
    },
  ],
};

void main() {
  for (final (goesOn, isMusic, plays) in [
    (WhileHidden.nothing, false, false),
    (WhileHidden.nothing, true, false),
    (WhileHidden.music, false, false),
    (WhileHidden.music, true, true),
    (WhileHidden.everything, false, true),
    (WhileHidden.everything, true, true),
  ]) {
    testWidgets('${isMusic ? 'a song' : 'a film'} ${plays ? 'plays on' : 'stops'} where ${goesOn.name} goes on', (
      tester,
    ) async {
      final title = _newTitle(isMusic: isMusic);
      final ctx = TestContext(tester, {
        'POST /Items/title/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': title['MediaSources']},
      });
      ctx.platform.whileHidden = goesOn;
      await ctx.start();
      await ctx.play(title);
      await ctx.settle();

      hideApp(tester);
      await ctx.settle();

      expect(ctx.session.player.playback.state.value.phase == PlaybackPhase.playing, plays);
      expect(ctx.socket.isOpen, plays);
      showApp(tester);
      await ctx.finish();
    });
  }
}
