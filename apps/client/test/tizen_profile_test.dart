import 'dart:convert';
import 'dart:io';

import 'package:client/platform/tizen/tizen_capabilities.dart';
import 'package:client/platform/tizen/tv_facts.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// To the letter, because other platforms share the code that writes it. A line that is meant to change is written anew
/// from what this test says it got.
const _file = 'test/tizen_profiles.jsonl';

const _choices = ConversionChoices(
  maxAudioChannels: 2,
  areChannelsForAll: true,
  maxWidth: 1920,
  isWidthForAll: true,
  videoCodec: 'hevc',
  audioCodec: 'eac3',
);

final _informed = TvFacts(
  platformVersion: '6.0',
  decoders: TvDecoders(video: {...videoQuestions}, sound: {...soundQuestions}),
);

DeviceProfile _describe(PlaybackCapabilities tv, {required bool isConverted, required ConversionChoices? choices}) =>
    mapDeviceProfile(
      tv,
      maxBitrate: 40000000,
      video: MediaStream.of(type: MediaStreamType.video, codec: 'hevc', width: 3840, bitDepth: 10),
      audio: MediaStream.of(type: MediaStreamType.audio, codec: 'dts', channels: 6),
      isConverted: isConverted,
      isLive: isConverted,
      choices: choices ?? const ConversionChoices(),
    );

void main() {
  test('a Samsung TV tells the server the same as ever', () {
    final told = [
      for (final (facts, :isConverted, :choices) in [
        (const TvFacts(platformVersion: '6.0'), isConverted: false, choices: null),
        (const TvFacts(platformVersion: '7.0', panelWidth: 1920, hasHdr: false), isConverted: false, choices: null),
        (_informed, isConverted: true, choices: null),
        (_informed, isConverted: false, choices: _choices),
      ])
        jsonEncode(_describe(tizenCapabilities(facts), isConverted: isConverted, choices: choices)),
    ];

    expect(told, File(_file).readAsLinesSync());
  });
}
