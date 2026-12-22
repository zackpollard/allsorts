import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

const _known = {'aac', 'ac3', 'eac3'};

MediaStream _sound(String codec, int? channels, {String? language = 'eng', String? title, bool isExternal = false}) =>
    MediaStream.of(
      type: MediaStreamType.audio,
      codec: codec,
      channels: channels,
      language: language,
      title: title,
      isExternal: isExternal,
    );

/// The server's choice is the first one.
int? _findSound(List<MediaStream> tracks, {int maxChannels = 6}) => findUntouchedSound(
  MediaSourceInfo.of(
    defaultAudioStreamIndex: 1,
    mediaStreams: [
      MediaStream.of(type: MediaStreamType.video, index: 0),
      for (final (index, track) in tracks.indexed) MediaStream({...track.json, 'Index': index + 1}),
    ],
  ),
  isPlayedAsIs: (audio) => _known.contains(audio.codec) && audio.channels! <= 6,
  maxChannels: maxChannels,
);

Map<String, Object?> _version(
  String id, {
  required int width,
  Duration length = const Duration(hours: 2),
  String? format3D,
}) => {
  'Id': id,
  'RunTimeTicks': length.inTicks,
  'Video3DFormat': ?format3D,
  'MediaStreams': [
    {'Type': 'Video', 'Width': width},
  ],
};

BaseItemDto _film(List<Map<String, Object?>> versions, {Duration position = Duration.zero}) => BaseItemDto({
  'Id': 'own',
  'MediaSources': versions,
  'UserData': {'PlaybackPositionTicks': position.inTicks},
});

void main() {
  group('findUntouchedSound', () {
    final trueHd = _sound('truehd', 8);
    final dolby = _sound('ac3', 6);

    for (final (name, tracks, found) in [
      ('takes the one that needs no converting', [trueHd, dolby], 2),
      ('takes it whichever way its language is written', [trueHd, _sound('ac3', 6, language: 'en-GB')], 2),
      ('leaves alone what plays as it is', [_sound('eac3', 6), dolby], null),
      ('keeps the language', [trueHd, _sound('ac3', 6, language: 'fre')], null),
      ('takes no guess at a language', [_sound('dts', 6, language: 'und'), _sound('ac3', 6, language: 'und')], null),
      ('keeps the surround sound', [trueHd, _sound('aac', 2)], null),
      ('takes no other sound that has to be converted', [trueHd, _sound('dts', 6)], null),
      ('takes no commentary', [trueHd, _sound('ac3', 6, title: "Director's Commentary"), dolby], 3),
      ('takes no description', [trueHd, _sound('ac3', 6, title: 'English (AD)')], null),
      ('is not put off by names that begin alike', [trueHd, _sound('ac3', 6, title: 'Adapted 5.1')], 2),
      ('takes nothing from another file', [trueHd, _sound('ac3', 6, isExternal: true)], null),
      ('has no opinion about stereo, where nobody marks the commentary', [_sound('dts', 2), _sound('ac3', 2)], null),
      ('has no opinion about sound that says little about itself', [_sound('dts', null), dolby], null),
      ('has no opinion without a choice of the server', <MediaStream>[], null),
    ]) {
      test(name, () => expect(_findSound(tracks), found));
    }

    test('converts for someone who wants stereo', () => expect(_findSound([trueHd, dolby], maxChannels: 2), isNull));
  });

  group('findUntouchedVersion', () {
    String? find(BaseItemDto item) =>
        findUntouchedVersion(item, isShownAsIs: (version) => version.videoStream!.width! <= 1920)?.id;
    final large = _version('own', width: 3840);
    final small = _version('hd', width: 1920);

    for (final (name, item, found) in [
      ('takes the first that needs no converting', _film([large, _version('8k', width: 7680), small]), 'hd'),
      ('leaves alone what is shown as it is', _film([_version('own', width: 1280), small]), null),
      ('takes no other that has to be converted', _film([large, _version('8k', width: 7680)]), null),
      ('goes on in the version someone stopped in', _film([large, small], position: const Duration(minutes: 5)), null),
      ('leaves another that was watched last at that', _film([_version('other', width: 3840), large, small]), null),
      ('takes no other cut', _film([large, _version('cut', width: 1920, length: const Duration(minutes: 100))]), null),
      ('takes no film in 3D', _film([large, _version('3d', width: 1920, format3D: 'HalfSideBySide')]), null),
      ('has no opinion about a film without files', _film([]), null),
    ]) {
      test(name, () => expect(find(item), found));
    }
  });

  test('canPlayPicture goes by the size, and by the limit someone set for all files', () {
    const capabilities = PlaybackCapabilities(
      containers: ['mkv'],
      video: [VideoSupport(codec: 'h264', maxWidth: 1920)],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
    );
    MediaSourceInfo version(int width) => MediaSourceInfo.of(
      mediaStreams: [MediaStream.of(type: MediaStreamType.video, codec: 'h264', width: width)],
    );
    bool can(int width, [ConversionChoices choices = const ConversionChoices()]) =>
        canPlayPicture(version(width), capabilities, choices: choices);

    expect([can(1920), can(3840)], [true, false]);
    expect(can(1920, const ConversionChoices(maxWidth: 1280)), isTrue);
    expect(can(1920, const ConversionChoices(maxWidth: 1280, isWidthForAll: true)), isFalse);
    expect(canPlayPicture(MediaSourceInfo.of(), capabilities), isTrue);
  });
}
