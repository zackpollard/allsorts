import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../preferences.dart';
import 'capabilities.dart';
import 'custom_quality.dart';

/// Pictures the server has to draw into the video.
const imageSubtitleCodecs = ['dvdsub', 'dvbsub', 'xsub', 'dvd_subtitle', 'dvb_subtitle'];

/// The pictures of Blu-ray discs. The app draws them by itself, as it does with text.
const pgsCodecs = ['pgssub', 'hdmv_pgs_subtitle'];

/// Text that comes with places, fonts, colours and movement. The app draws it as well, but some devices are too slow for
/// the busiest files.
const styledSubtitleCodecs = ['ass', 'ssa'];
const _plainSubtitleCodecs = ['subrip', 'srt', 'vtt', 'webvtt', 'mov_text', 'text', 'ttml'];

/// Files are rarely exact about how many pictures a second they have.
const _rateMargin = 1;

/// What someone wants from a server that has to convert a video.
class ConversionChoices {
  const ConversionChoices({
    this.maxAudioChannels,
    this.areChannelsForAll = false,
    this.maxWidth,
    this.isWidthForAll = false,
    this.videoCodec,
    this.audioCodec,
    this.drawnIn = DrawnInSubtitles.pictures,
  });

  ConversionChoices.of(DevicePreferences device)
    : maxAudioChannels = device.maxAudioChannels.value,
      areChannelsForAll = device.areChannelsForAll.value,
      maxWidth = device.maxConvertedWidth.value,
      isWidthForAll = device.isWidthForAll.value,
      videoCodec = device.convertedVideoCodec.value,
      audioCodec = device.convertedAudioCodec.value,
      drawnIn = device.drawnInSubtitles.value;

  /// The same with a quality that someone put together for what they watch. That goes before the settings for everything.
  /// The codec in those counts for nothing where [isServerSlow].
  ConversionChoices withCustom(CustomQuality custom, {bool isServerSlow = false}) => ConversionChoices(
    maxAudioChannels: maxAudioChannels,
    areChannelsForAll: areChannelsForAll,
    maxWidth: custom.width,
    videoCodec: custom.codec ?? (isServerSlow ? null : videoCodec),
    audioCodec: audioCodec,
    drawnIn: drawnIn,
  );

  final int? maxAudioChannels;

  /// Whether sound with more channels is converted as well, instead of only keeping converted sound below the limit.
  final bool areChannelsForAll;

  /// Of the screen that a picture has to fit onto, see [fitScreen].
  final int? maxWidth;

  /// Whether wider files are converted as well, instead of only keeping converted ones below the limit.
  final bool isWidthForAll;
  final String? videoCodec;
  final String? audioCodec;
  final DrawnInSubtitles drawnIn;
}

/// Formats the server draws into the picture. The rest is drawn by the app.
List<String> listDrawnInCodecs(DrawnInSubtitles drawnIn) => [
  ...imageSubtitleCodecs,
  if (drawnIn != DrawnInSubtitles.pictures) ...styledSubtitleCodecs,
  if (drawnIn == DrawnInSubtitles.all) ...[...pgsCodecs, ..._plainSubtitleCodecs],
];

bool isPgs(MediaStream subtitle) => pgsCodecs.contains(subtitle.codec?.toLowerCase());

bool isStyled(MediaStream subtitle) => styledSubtitleCodecs.contains(subtitle.codec?.toLowerCase());

/// Whether the device plays a track of a file without help, by the same rules as in the profile below.
bool canPlaySound(
  MediaStream audio,
  PlaybackCapabilities capabilities, {
  ConversionChoices choices = const ConversionChoices(),
}) =>
    isKnownSound(audio, capabilities) &&
    (audio.channels ?? 0) <= _findMaxChannelsAsIs(audio.codec?.toLowerCase(), capabilities, choices);

/// How many channels the sound has at most that the server converts.
int findMaxChannels(PlaybackCapabilities capabilities, ConversionChoices choices) => _least(
  capabilities.findMaxChannels(_findSoundToConvertTo(capabilities, choices, isSurround: true)),
  choices.maxAudioChannels,
);

int _findMaxChannelsAsIs(String? codec, PlaybackCapabilities capabilities, ConversionChoices choices) =>
    _least(capabilities.findMaxChannels(codec), choices.areChannelsForAll ? choices.maxAudioChannels : null);

/// Null leaves it to the server, which takes the first it may use.
String? _findSoundToConvertTo(
  PlaybackCapabilities capabilities,
  ConversionChoices choices, {
  required bool isSurround,
}) => [
  choices.audioCodec,
  if (isSurround) capabilities.surroundCodec,
].where(capabilities.segmentAudioCodecs.contains).firstOrNull;

bool isKnownSound(MediaStream audio, PlaybackCapabilities capabilities) =>
    capabilities.soundCodecs.contains(audio.codec?.toLowerCase());

typedef ScreenSize = ({int width, int height});

/// The largest picture on a screen of 16 to 9 that is as wide as [maxWidth]. For one that stands on its side, so does the
/// screen.
ScreenSize fitScreen(int maxWidth, {required MediaStream? video}) {
  final other = maxWidth * 9 ~/ 16;
  final isUpright = video != null && _isUpright(video);
  return isUpright ? (width: other, height: maxWidth) : (width: maxWidth, height: other);
}

/// Whether the whole of [video] is on that screen as it is.
bool fitsScreen(MediaStream video, int maxWidth) {
  final (long, short) = switch (video) {
    MediaStream(:final int width, :final int height) => (max(width, height), min(width, height)),
    MediaStream(:final width) => (width ?? 0, 0),
  };
  return long > 0 && long <= maxWidth && short <= maxWidth * 9 ~/ 16;
}

/// Turning what a phone has filmed is up to the player, or to the server before it makes the picture smaller.
bool _isUpright(MediaStream video) {
  final isTall = (video.height ?? 0) > (video.width ?? 0);
  return (video.rotation ?? 0) % 180 == 0 ? isTall : !isTall;
}

/// Whether the picture of a version is shown without converting it. Packaging it anew leaves it as it is.
bool canPlayPicture(
  MediaSourceInfo version,
  PlaybackCapabilities capabilities, {
  ConversionChoices choices = const ConversionChoices(),
}) {
  final video = version.videoStream;
  final maxWidth = choices.isWidthForAll ? choices.maxWidth : null;
  return video == null ||
      (_canPlayPicture(video, capabilities) &&
          (maxWidth == null || max(video.width ?? 0, video.height ?? 0) <= maxWidth));
}

/// Whether the device plays a video as it is, by the same rules as in the profile below. What the video does not
/// say about itself is taken to be fine, as the server does.
bool _canPlayPicture(MediaStream video, PlaybackCapabilities capabilities) {
  final support = capabilities.video.where((support) => support.codec == video.codec?.toLowerCase()).firstOrNull;
  if (support == null) {
    return false;
  }

  bool isWithin(num? value, num? limit) => value == null || limit == null || value <= limit;
  final MediaStream(:profile, :width, :height) = video;
  final (across, down) = _isTurned(video, support) ? (height, width) : (width, height);
  return isWithin(across, support.maxWidth) &&
      isWithin(down, support.maxHeight) &&
      isWithin(video.bitDepth, support.maxBitDepth) &&
      isWithin(video.level, support.maxLevel) &&
      (profile == null || support.profiles.isEmpty || support.profiles.contains(profile)) &&
      (support.isInterlacedShown || video.isInterlaced != true) &&
      (video.videoRangeType == null ||
          support.ranges.followedBy(support.rangesInFiles).contains(video.videoRangeType)) &&
      support.rates
          .where((rate) => (across ?? 0) > rate.above)
          .every((rate) => isWithin(video.referenceFrameRate, rate.perSecond + _rateMargin));
}

/// Whether the limits of a decoder are to be read with their sides the other way round.
bool _isTurned(MediaStream? video, VideoSupport support) => switch (video) {
  MediaStream(:final int width, :final int height) => support.isUprightShown && height > width,
  _ => false,
};

/// Whether the device plays a whole file by itself, where the server is not there to be asked.
bool canPlayFile(
  MediaSourceInfo file,
  PlaybackCapabilities capabilities, {
  ConversionChoices choices = const ConversionChoices(),
}) {
  final containers = [...?file.container?.toLowerCase().split(',')];
  final video = file.videoStream;
  final support = capabilities.video.where((support) => support.codec == video?.codec?.toLowerCase()).firstOrNull;
  bool isRefused(String container) =>
      support != null &&
      support.refusedTags.followedBy(support.refusedTagsIn[container] ?? const []).contains(video?.codecTag);
  bool isKnown(String container) => video == null
      ? capabilities.audioContainers.contains(container)
      : !isRefused(container) &&
            (capabilities.containers.contains(container) ||
                (capabilities.codecsIn[container]?.contains(video.codec?.toLowerCase()) ?? false));
  final sound = file.audioStreams;
  return containers.any(isKnown) &&
      canPlayPicture(file, capabilities, choices: choices) &&
      (sound.isEmpty || sound.any((track) => canPlaySound(track, capabilities, choices: choices))) &&
      file.mediaStreams.length <= (capabilities.maxStreams ?? file.mediaStreams.length);
}

/// Describes a device to the server, which then decides how to deliver a video.
DeviceProfile mapDeviceProfile(
  PlaybackCapabilities capabilities, {
  required int maxBitrate,
  MediaStream? video,
  MediaStream? audio,
  bool isConverted = false,
  bool isLive = false,
  bool areSubtitlesDrawnIn = false,
  ConversionChoices choices = const ConversionChoices(),
}) {
  ProfileCondition condition(ProfileConditionType type, ProfileConditionValue property, String value) =>
      ProfileCondition.of(condition: type, property: property, value: value, isRequired: false);
  ProfileCondition atMost(ProfileConditionValue property, int value) =>
      condition(ProfileConditionType.lessThanEqual, property, '$value');
  ProfileCondition isNotTagged(String tag) =>
      condition(ProfileConditionType.notEquals, ProfileConditionValue.videoCodecTag, tag);
  List<String> preferring(String? codec, List<String> codecs) =>
      codecs.contains(codec) ? [codec!, ...codecs.where((other) => other != codec)] : codecs;

  final maxAudioChannels = findMaxChannels(capabilities, choices);
  final maxStreams = capabilities.maxStreams;
  final maxWidth = choices.maxWidth;
  final maxForAll = choices.isWidthForAll ? maxWidth : null;
  final isTall = (video?.height ?? 0) > (video?.width ?? 0);
  final drawnIn = areSubtitlesDrawnIn ? DrawnInSubtitles.all : choices.drawnIn;
  final codecsToConvertTo = preferring(choices.videoCodec, capabilities.segmentVideoCodecs);
  final isSurround = min(audio?.channels ?? 0, maxAudioChannels) > stereoChannels;
  final soundToConvertTo = _findSoundToConvertTo(capabilities, choices, isSurround: isSurround);
  // Of all codecs the server may send it takes the lowest limit, whichever it then sends. So it hears only of
  // those that matter for this video.
  final codecsToLimit = {
    if (video != null && !isConverted) video.codec?.toLowerCase(),
    if (isConverted || (video != null && !_canPlayPicture(video, capabilities))) codecsToConvertTo.firstOrNull,
  };
  return DeviceProfile.of(
    maxStreamingBitrate: maxBitrate,
    maxStaticBitrate: maxBitrate,
    directPlayProfiles: [
      DirectPlayProfile.of(
        type: DlnaProfileType.video,
        container: capabilities.containers.join(','),
        videoCodec: capabilities.video.map((video) => video.codec).join(','),
        audioCodec: capabilities.soundCodecs.join(','),
      ),
      for (final MapEntry(key: container, value: codecs) in capabilities.codecsIn.entries)
        DirectPlayProfile.of(
          type: DlnaProfileType.video,
          container: container,
          videoCodec: codecs.join(','),
          audioCodec: capabilities.soundCodecs.join(','),
        ),
      DirectPlayProfile.of(
        type: DlnaProfileType.audio,
        container: capabilities.audioContainers.join(','),
        audioCodec: capabilities.soundCodecs.join(','),
      ),
    ],
    transcodingProfiles: [
      TranscodingProfile.of(
        type: DlnaProfileType.video,
        context: EncodingContext.streaming,
        protocol: MediaStreamProtocol.hls,
        // For channels, servers look at no other. The planner has the say about what they then send.
        container: (isLive ? SegmentFormat.ts : capabilities.segmentFormat).container,
        videoCodec: codecsToConvertTo.join(','),
        audioCodec: preferring(soundToConvertTo, capabilities.segmentAudioCodecs).join(','),
        maxAudioChannels: '$maxAudioChannels',
        breakOnNonKeyFrames: false,
        // A broadcast comes in no faster than it is watched, so waiting for three pieces takes nine seconds.
        minSegments: isLive ? 1 : null,
        conditions: [if (maxWidth != null) atMost(ProfileConditionValue.width, maxWidth)],
      ),
      TranscodingProfile.of(
        type: DlnaProfileType.audio,
        context: EncodingContext.streaming,
        protocol: MediaStreamProtocol.hls,
        container: capabilities.segmentFormat.container,
        audioCodec: capabilities.segmentAudioCodecs.first,
        maxAudioChannels: '$stereoChannels',
      ),
    ],
    containerProfiles: [
      if (maxStreams != null)
        ContainerProfile.of(
          type: DlnaProfileType.video,
          conditions: [atMost(ProfileConditionValue.numStreams, maxStreams)],
        ),
    ],
    codecProfiles: [
      for (final (support, :isTurned) in [
        for (final support in capabilities.video) (support, isTurned: _isTurned(video, support)),
      ]) ...[
        for (final (:containers, :ranges) in _splitByContainer(support, capabilities))
          CodecProfile.of(
            type: CodecType.video,
            codec: support.codec,
            container: containers?.join(','),
            conditions: [
              atMost(
                ProfileConditionValue.width,
                _least(isTurned ? support.maxHeight : support.maxWidth, isTall ? null : maxForAll),
              ),
              atMost(
                ProfileConditionValue.height,
                _least(isTurned ? support.maxWidth : support.maxHeight, isTall ? maxForAll : null),
              ),
              atMost(ProfileConditionValue.videoBitDepth, support.maxBitDepth),
              if (support.maxLevel case final int level) atMost(ProfileConditionValue.videoLevel, level),
              condition(
                ProfileConditionType.equalsAny,
                ProfileConditionValue.videoRangeType,
                ranges.map((range) => range.value).join('|'),
              ),
              ...support.refusedTags.map(isNotTagged),
              if (support.profiles.isNotEmpty)
                condition(
                  ProfileConditionType.equalsAny,
                  ProfileConditionValue.videoProfile,
                  support.profiles.join('|'),
                ),
              if (!support.isInterlacedShown)
                condition(ProfileConditionType.notEquals, ProfileConditionValue.isInterlaced, 'true'),
            ],
          ),
        for (final MapEntry(key: container, value: tags) in support.refusedTagsIn.entries)
          CodecProfile.of(
            type: CodecType.video,
            codec: support.codec,
            container: container,
            conditions: [...tags.map(isNotTagged)],
          ),
        for (final rate in codecsToLimit.contains(support.codec) ? support.rates : const <RateLimit>[])
          CodecProfile.of(
            type: CodecType.video,
            codec: support.codec,
            applyConditions: [
              condition(
                ProfileConditionType.greaterThanEqual,
                isTurned ? ProfileConditionValue.height : ProfileConditionValue.width,
                '${rate.above + 1}',
              ),
            ],
            conditions: [atMost(ProfileConditionValue.videoFramerate, rate.perSecond + _rateMargin)],
          ),
      ],
      for (final codecs in _splitByDecoder(capabilities))
        CodecProfile.of(
          type: CodecType.videoAudio,
          codec: codecs?.join(','),
          conditions: [
            atMost(ProfileConditionValue.audioChannels, _findMaxChannelsAsIs(codecs?.first, capabilities, choices)),
          ],
        ),
    ],
    subtitleProfiles: [
      if (drawnIn != DrawnInSubtitles.all)
        // Without a word about these the server draws them in, since it turns them into nothing else.
        for (final codec in ['vtt', if (drawnIn == DrawnInSubtitles.pictures) ...styledSubtitleCodecs, ...pgsCodecs])
          SubtitleProfile.of(format: codec, method: SubtitleDeliveryMethod.external),
      for (final codec in listDrawnInCodecs(drawnIn))
        SubtitleProfile.of(format: codec, method: SubtitleDeliveryMethod.encode),
    ],
  );
}

/// The rules for a video depend on what it comes in, when some of it only plays from a file.
List<({List<String>? containers, List<VideoRangeType> ranges})> _splitByContainer(
  VideoSupport video,
  PlaybackCapabilities capabilities,
) {
  if (video.rangesInFiles.isEmpty) {
    return [(containers: null, ranges: video.ranges)];
  }

  final streamed = capabilities.segmentFormat.files;
  return [
    (
      containers: [...capabilities.containers.where((container) => !streamed.contains(container))],
      ranges: [...video.ranges, ...video.rangesInFiles],
    ),
    (containers: streamed, ranges: video.ranges),
  ];
}

/// The codecs that each rule for sound is about, because a receiver may take more channels than the device itself. Null for
/// all of them, where there is no receiver.
List<List<String>?> _splitByDecoder(PlaybackCapabilities capabilities) {
  final passedOn = capabilities.passedOn;
  final others = [...capabilities.audioCodecs.where((codec) => !passedOn.containsKey(codec))];
  return passedOn.isEmpty
      ? const [null]
      : [
          if (others.isNotEmpty) others,
          for (final codec in passedOn.keys) [codec],
        ];
}

int _least(int limit, int? wish) => wish == null ? limit : min(limit, wish);
