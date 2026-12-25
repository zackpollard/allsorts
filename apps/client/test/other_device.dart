import 'package:core/core.dart';

import 'harness.dart';

/// What an app like the official one says it can do.
const otherCommands = [
  'SetVolume',
  'Mute',
  'SetAudioStreamIndex',
  'SetSubtitleStreamIndex',
  'SetRepeatMode',
  'MoveUp',
  'MoveLeft',
  'Select',
  'Back',
  'SendString',
  'DisplayMessage',
  'GoHome',
];

/// Another device of this person, as the server tells of it.
Map<String, Object?> newDevice({
  Map<String, Object?>? item,
  Map<String, Object?> play = const {},
  List<String> commands = otherCommands,
}) => {
  'Id': 's2',
  'DeviceId': 'bedroom',
  'DeviceName': 'Bedroom',
  'Client': 'Jellyfin Web',
  'UserId': 'u1',
  'SupportsRemoteControl': true,
  'SupportedCommands': commands,
  'NowPlayingItem': ?item,
  'PlayState': {
    'PositionTicks': const Duration(minutes: 10).inTicks,
    'CanSeek': true,
    'IsPaused': false,
    'IsMuted': false,
    'VolumeLevel': 50,
    ...play,
  },
};

/// Like what a server sends about a film that plays: with its tracks, without its files.
Map<String, Object?> newPlayingFilm(int number) => {
  ...newFilm(number),
  'MediaSources': const <Object>[],
  'MediaStreams': [
    {'Type': 'Audio', 'Index': 1, 'DisplayTitle': 'English'},
    {'Type': 'Audio', 'Index': 2, 'DisplayTitle': 'French'},
    {'Type': 'Subtitle', 'Index': 3, 'DisplayTitle': 'Dutch'},
  ],
};
