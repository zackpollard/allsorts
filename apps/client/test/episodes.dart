import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const episodeLength = Duration(minutes: 30);

Map<String, Object?> newSubtitle(int index, String title, {bool isText = true}) => {
  'Type': 'Subtitle',
  'Index': index,
  'Codec': isText ? 'subrip' : 'PGSSUB',
  'DisplayTitle': title,
  'IsTextSubtitleStream': isText,
  'SupportsExternalStream': isText,
};

/// Thirty minutes long, with an intro after half a minute and credits for the last two minutes.
Map<String, Object?> newEpisode(int number, {List<Map<String, Object?>> versions = const []}) => {
  'Id': 'e$number',
  'Name': 'Episode $number',
  'Type': 'Episode',
  'MediaType': 'Video',
  'SeriesId': 'series',
  'SeriesName': 'The Series',
  'IndexNumber': number,
  'ParentIndexNumber': 1,
  'RunTimeTicks': episodeLength.inTicks,
  'Chapters': [
    {'Name': 'Opening', 'StartPositionTicks': 0},
    {'Name': 'The harbour', 'StartPositionTicks': const Duration(minutes: 10).inTicks},
  ],
  'MediaSources': [
    {
      'Id': 'e$number',
      'Name': 'Small',
      'Container': 'mkv',
      'Bitrate': 9000000,
      'RunTimeTicks': episodeLength.inTicks,
      'SupportsDirectPlay': true,
      'SupportsTranscoding': true,
      'HasSegments': true,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': [
        {
          'Type': 'Video',
          'Index': 0,
          'Codec': 'h264',
          'BitRate': 8800000,
          'Width': 1920,
          'Height': 1080,
          'RealFrameRate': 23.976,
        },
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'English'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'DisplayTitle': 'French'},
        newSubtitle(3, 'Danish'),
        newSubtitle(4, 'German'),
      ],
    },
    ...versions,
  ],
};

Map<String, Object?> newSubtitleLines(String text) => {
  'TrackEvents': [
    {
      'StartPositionTicks': const Duration(seconds: 1).inTicks,
      'EndPositionTicks': const Duration(seconds: 20).inTicks,
      'Text': text,
    },
  ],
};

Map<String, Object?> newSegment(String type, {required Duration from, required Duration to}) => {
  'Id': type,
  'ItemId': 'e1',
  'Type': type,
  'StartTicks': from.inTicks,
  'EndTicks': to.inTicks,
};

/// A series of two episodes, for someone who may do everything with them.
Map<String, Object?> newSeriesAnswers({UserPolicy? policy}) => {
  for (final number in [1, 2]) ...{
    'GET /Items/e$number': newEpisode(number),
    'POST /Items/e$number/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': newEpisode(number)['MediaSources']},
    'GET /Videos/e$number/e$number/Subtitles/3/0/Stream.js': newSubtitleLines('Goddag'),
    'GET /Videos/e$number/e$number/Subtitles/4/0/Stream.js': newSubtitleLines('Guten Tag'),
  },
  'GET /Shows/series/Episodes': newPage([newEpisode(1), newEpisode(2)]),
  'GET /MediaSegments/e1': newPage([
    newSegment('Intro', from: const Duration(seconds: 30), to: const Duration(seconds: 90)),
    newSegment('Outro', from: const Duration(minutes: 28), to: episodeLength),
  ]),
  'GET /Users/Me': {
    'Id': 'u1',
    'Name': 'Zed',
    'Policy': (policy ?? UserPolicy.of(enableSubtitleManagement: true, enableVideoPlaybackTranscoding: true)).json,
    'Configuration': {'EnableNextEpisodeAutoPlay': true},
  },
};
