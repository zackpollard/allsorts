import 'package:client/i18n.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _own = CustomQuality(codec: 'av1', lines: 1080, most: 4000000);

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return loadStrings(ReadingPreferences(MemoryStore(), 'zed'));
  });

  const made = TranscodingInfo({
    'IsVideoDirect': false,
    'VideoCodec': 'av1',
    'AudioCodec': 'aac',
    'Width': 1920,
    'Height': 1080,
    'Bitrate': 3900000,
    'TranscodeReasons': ['DirectPlayError'],
  });
  const state = PlaybackState(custom: _own, maxBitrate: 4000000, method: PlayMethod.transcode);

  test('has what somebody chose, and what really comes', () {
    expect(describePlayback(state, made, null), [
      ('Playing', 'Picture converted by your server'),
      ('Quality', 'Custom: AV1 · 1080p · 4 Mbps'),
      ('Sent as', 'AV1  ·  1920\u00a0×\u00a01080  ·  AAC  ·  3.9\u00a0Mbps'),
      ('Because', 'This app asked for it'),
    ]);
  });

  test('has why it is something else once the server was too slow', () {
    final rows = describePlayback(state, made, null, isCodecSkipped: true);
    expect(rows.last, ('Because', 'Your server is too slow for AV1  ·  This app asked for it'));
  });

  test('has the same where the file itself plays instead', () {
    const state = PlaybackState(custom: _own, method: PlayMethod.directPlay);
    expect(describePlayback(state, null, null, isCodecSkipped: true), [
      ('Playing', 'The original file'),
      ('Quality', 'Custom: AV1 · 1080p · 4 Mbps'),
      ('Because', 'Your server is too slow for AV1'),
    ]);
  });

  test('has nothing about it for whoever has none', () {
    final rows = describePlayback(const PlaybackState(maxBitrate: 4000000), made, null);
    expect([for (final (label, _) in rows) label], isNot(contains('Quality')));
  });

  test('has what a copy on this device consists of', () {
    final copy = TitleCopy(
      recipe: '',
      size: 1,
      isPictureKept: false,
      quality: const Quality.custom(_own),
      promised: const StreamFacts(codec: 'av1', width: 1920, height: 1080, bitrate: 4000000),
      made: const StreamFacts(codec: 'av1', width: 1920, height: 1080, bitrate: 2500000),
    );
    final state = PlaybackState(method: PlayMethod.directPlay, copy: copy, custom: const CustomQuality(lines: 360));
    expect(describePlayback(state, null, null, isFromHere: true), [
      ('Playing', 'Picture converted by your server'),
      ('Quality', 'Custom: AV1 · 1080p · 4 Mbps'),
      (t('on_this_device'), 'AV1  ·  1920\u00a0×\u00a01080  ·  2.5\u00a0Mbps'),
    ]);
  });

  test('has no wish that has nothing to do with a file on this device', () {
    const state = PlaybackState(method: PlayMethod.directPlay, custom: _own);
    expect(describePlayback(state, null, null, isFromHere: true), [('Playing', 'The original file')]);
  });
}
