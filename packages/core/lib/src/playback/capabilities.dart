import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'player.dart';

/// How much a player loads ahead. Of a whole file up to [bytes] or [length], whichever comes first. Of a video in pieces
/// it asks for the next one when it has less than [pieces] left.
typedef PlayerRoom = ({int bytes, Duration length, Duration pieces});

extension FileRoom on PlayerRoom {
  /// How much of a whole file with so many bits a second it holds.
  Duration holds(int bitrate) {
    final byBytes = Duration(microseconds: (bytes * 8 / bitrate * Duration.microsecondsPerSecond).round());
    return byBytes < length ? byBytes : length;
  }
}

enum SegmentFormat {
  ts('ts', files: ['ts', 'mpegts', 'm2ts']),
  fmp4('mp4', files: ['mp4', 'm4v', 'mov']);

  const SegmentFormat(this.container, {required this.files});

  final String container;

  /// Whole files of the same kind.
  final List<String> files;
}

/// The most pictures a second, of videos wider than [above].
typedef RateLimit = ({int above, int perSecond});

class VideoSupport {
  const VideoSupport({
    required this.codec,
    this.maxWidth = 3840,
    this.maxHeight = 2160,
    this.isUprightShown = false,
    this.maxBitDepth = 8,
    this.maxLevel,
    this.ranges = const [VideoRangeType.sdr],
    this.rangesInFiles = const [],
    this.refusedTags = const [],
    this.refusedTagsIn = const {},
    this.profiles = const [],
    this.rates = const [],
    this.isInterlacedShown = true,
  });

  final String codec;
  final int maxWidth;
  final int maxHeight;

  /// Whether a video may as well stand on its side, as those that phones make do. The limits are then for its longer and
  /// its shorter side.
  final bool isUprightShown;
  final int maxBitDepth;
  final int? maxLevel;
  final List<VideoRangeType> ranges;

  /// What plays as well as long as it is left as it is. Repackaged, the server has to take out what the device
  /// does not understand, which it only does for ranges it was not told of.
  final List<VideoRangeType> rangesInFiles;

  /// Names for this codec in an MP4 that the player does not know. Repackaged, the same video plays.
  final List<String> refusedTags;

  /// The same for some kinds of file only.
  final Map<String, List<String>> refusedTagsIn;

  /// The variants of the codec that play, by the server's names. Empty for all of them.
  final List<String> profiles;
  final List<RateLimit> rates;

  /// Whether the player makes whole pictures of those that come in halves, as many broadcasts have them. If not, the
  /// server does.
  final bool isInterlacedShown;

  /// The same for a copy that a server makes of a file, which is a file in the end. A server converts to the first profile
  /// that it is told of, and the simpler ones of H.264 need more bits for the same picture.
  VideoSupport get forCopies => VideoSupport(
    codec: codec,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    isUprightShown: isUprightShown,
    maxBitDepth: maxBitDepth,
    maxLevel: maxLevel,
    ranges: [...ranges, ...rangesInFiles],
    refusedTags: refusedTags,
    refusedTagsIn: refusedTagsIn,
    profiles: [
      ...{if (profiles.contains(_bestProfile)) _bestProfile, ...profiles},
    ],
    rates: rates,
    isInterlacedShown: isInterlacedShown,
  );

  static const _bestProfile = 'High';
}

/// What a device can play. Each platform supplies one; shared code reads it
/// instead of asking which platform it is on.
class PlaybackCapabilities {
  const PlaybackCapabilities({
    required this.containers,
    required this.video,
    required this.audioCodecs,
    required this.segmentFormat,
    required this.segmentVideoCodecs,
    required this.segmentAudioCodecs,
    this.fmp4VideoCodecs = const [],
    this.surroundCodec,
    this.passedOn = const {},
    this.codecsIn = const {},
    this.maxAudioChannels = 6,
    this.audioContainers = const ['mp3', 'flac', 'm4a', 'm4b', 'aac'],
    this.isGapless = false,
    this.canSeekGrowing = false,
    this.opensPieceLists = false,
    this.hasQualities = false,
    this.beginsAnywhere = true,
    this.stopsForSubtitles = false,
    this.piecesAhead,
    this.room,
    this.maxStreams,
    this.speeds = const [1],
    this.pictureShapes = const [PictureShape.fit],
    this.hdr = const [],
    this.hasScreenRates = false,
    this.isReported = false,
  });

  final List<String> containers;

  /// Kinds of file that only play with some of the codecs.
  final Map<String, List<String>> codecsIn;
  final List<VideoSupport> video;

  /// What the device decodes by itself.
  final List<String> audioCodecs;
  final SegmentFormat segmentFormat;

  /// Preferred first: the server converts to the first and copies any of them.
  final List<String> segmentVideoCodecs;
  final List<String> segmentAudioCodecs;

  /// What the player takes in pieces as well, but only in fMP4 and not in the [segmentFormat]. The server converts to it when
  /// somebody asks for that.
  final List<String> fmp4VideoCodecs;

  /// What sound with more than two channels is converted to instead. From other codecs, soundbars and receivers often
  /// get no more than two of them.
  final String? surroundCodec;

  /// Sound that goes on to a receiver as it is, which decodes it: the most channels it takes of each codec.
  final Map<String, int> passedOn;

  /// Of what the device decodes by itself.
  final int maxAudioChannels;

  /// For music, which has files of its own. Audiobooks come as M4B, which is M4A by another name.
  final List<String> audioContainers;

  /// Whether one song can go over into the next. See [VideoPlayer.expect].
  final bool isGapless;

  /// Whether the player can move around in a video that is still being made, counting from its first piece.
  /// If not, it is opened again instead.
  final bool canSeekGrowing;

  /// Whether the player is given the list of the pieces of a video, and not the one of its versions. The server lists each
  /// film in HDR there a second time, converted to ordinary colours, and a player may choose that one.
  final bool opensPieceLists;

  /// Whether the player goes over from one quality of a video to another without a gap. See [PlayerSession.setBitrate].
  final bool hasQualities;

  /// Whether the player begins where it is told to in a video that comes in pieces. If not, it loads the first piece before
  /// it goes there.
  final bool beginsAnywhere;

  /// Whether the picture stands still for a moment as the player begins to hand out subtitles of its file.
  final bool stopsForSubtitles;

  /// How many pieces of a video that is still being made the player loads ahead before it rests, counting them as long
  /// as the longest. Lets us work out how much it has when it does not say so.
  final int? piecesAhead;

  /// How much of a finished video the player has room for, for the same reason.
  final PlayerRoom? room;

  /// The most tracks a file may have, of all kinds together.
  final int? maxStreams;

  /// How fast the player can play, slowest first, where 1 is normal.
  final List<double> speeds;
  final List<PictureShape> pictureShapes;

  /// The kinds of HDR the screen shows as they were made. Videos of another kind may play all the same, by what they
  /// have inside for screens like this one.
  final List<VideoRangeType> hdr;

  /// Whether the player can have the screen show more or fewer pictures a second than it does now.
  final bool hasScreenRates;

  /// Whether the device said so itself. If not, this is what its maker publishes, or what the player that comes with the
  /// app does on any computer.
  final bool isReported;

  /// What somebody can have a video converted to for this device, the simplest first. A channel comes in TS, where there is no
  /// AV1.
  List<String> listCodecs({bool isLive = false}) => [
    for (final codec in convertedCodecs)
      if (segmentVideoCodecs.contains(codec) || (!isLive && fmp4VideoCodecs.contains(codec)))
        if (!isLive || codec != 'av1')
          if (video.any((support) => support.codec == codec)) codec,
  ];

  /// The same device, for which everything comes in fMP4 because of [codec], or as ever where that need not be.
  PlaybackCapabilities forCodec(String? codec) => codec == null || !fmp4VideoCodecs.contains(codec)
      ? this
      : PlaybackCapabilities(
          containers: containers,
          codecsIn: codecsIn,
          video: video,
          audioCodecs: audioCodecs,
          segmentFormat: SegmentFormat.fmp4,
          segmentVideoCodecs: [...segmentVideoCodecs, ...fmp4VideoCodecs],
          // Players know this one in files of its own and in TS.
          segmentAudioCodecs: [...segmentAudioCodecs.where((codec) => codec != 'mp3')],
          surroundCodec: surroundCodec,
          passedOn: passedOn,
          maxAudioChannels: maxAudioChannels,
          audioContainers: audioContainers,
          maxStreams: maxStreams,
        );

  /// All kinds of sound that can be heard, whoever decodes them.
  List<String> get soundCodecs => [...audioCodecs, ...passedOn.keys.where((codec) => !audioCodecs.contains(codec))];

  /// The most channels of a kind of sound.
  int findMaxChannels(String? codec) => switch (passedOn[codec]) {
    null => maxAudioChannels,
    final passed when audioCodecs.contains(codec) => max(passed, maxAudioChannels),
    final passed => passed,
  };
}
