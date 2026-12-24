import 'dart:convert';
import 'dart:io';

import 'package:client/platform/android/android_capabilities.dart' as android;
import 'package:client/platform/shared/mpv/mpv_capabilities.dart';
import 'package:client/platform/tizen/tizen_capabilities.dart';
import 'package:client/platform/tizen/tv_facts.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'android_capabilities_test.dart' show newPhilips;

/// To the letter, because all platforms share the code that writes it. A line that is meant to change is written anew
/// from what this test says it got.
const _folder = 'test/told_profiles';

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

DeviceProfile _describe(
  PlaybackCapabilities device, {
  required bool isConverted,
  required ConversionChoices? choices,
}) => mapDeviceProfile(
  device,
  maxBitrate: 40000000,
  video: MediaStream.of(type: MediaStreamType.video, codec: 'hevc', width: 3840, bitDepth: 10),
  audio: MediaStream.of(type: MediaStreamType.audio, codec: 'dts', channels: 6),
  isConverted: isConverted,
  isLive: isConverted,
  choices: choices ?? const ConversionChoices(),
);

void main() {
  final philips = android.readCapabilities(newPhilips());
  // Linux, macOS and Windows all have it.
  final mpv = mpvCapabilities(ownAbilities);
  for (final (name, cases) in [
    (
      'samsung',
      [
        (tizenCapabilities(const TvFacts(platformVersion: '6.0')), isConverted: false, choices: null),
        (
          tizenCapabilities(const TvFacts(platformVersion: '7.0', panelWidth: 1920, hasHdr: false)),
          isConverted: false,
          choices: null,
        ),
        (tizenCapabilities(_informed), isConverted: true, choices: null),
        (tizenCapabilities(_informed), isConverted: false, choices: _choices),
      ],
    ),
    (
      'android_tv',
      [
        (android.publishedCapabilities, isConverted: false, choices: null),
        (philips, isConverted: false, choices: null),
        (philips, isConverted: true, choices: null),
        (philips, isConverted: false, choices: _choices),
      ],
    ),
    ('mpv', [(mpv, isConverted: false, choices: null), (mpv, isConverted: true, choices: _choices)]),
  ]) {
    test('$name tells the server the same as ever', () {
      final told = [
        for (final (device, :isConverted, :choices) in cases)
          jsonEncode(_describe(device, isConverted: isConverted, choices: choices)),
      ];

      expect(told, File('$_folder/$name.jsonl').readAsLinesSync());
    });
  }
}
