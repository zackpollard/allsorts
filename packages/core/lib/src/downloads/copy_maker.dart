import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../playback/capabilities.dart';
import '../playback/device_profile.dart';
import '../playback/title_copy.dart';
import '../playback/untouched.dart';
import '../ports.dart';

/// Why there is no copy of a file for this device.
enum CopyRefusal {
  /// The server does not convert for this person.
  notAllowed,

  /// The server does not know how, or this device plays no such files.
  impossible,
}

/// The sounds are the tracks of which one can be inside, by their index. Those that this person may not have converted are
/// not among them. There can be some without a copy, when the wanted one is none of them.
typedef CopyAnswer = ({TitleCopy? copy, List<int> sounds, CopyRefusal? refusal});

/// Asks a server what it would make of files that this device does not play. It decides as it does for playing: the picture
/// is taken over whenever this device can show it, and sound that it plays stays as it is.
class CopyMaker {
  const CopyMaker({
    required JellyfinClient client,
    required PlaybackCapabilities capabilities,
    required ConversionChoices choices,
    required UserPolicy? policy,
    required Logger logger,
  }) : _client = client,
       _capabilities = capabilities,
       _choices = choices,
       _policy = policy,
       _logger = logger;

  final JellyfinClient _client;
  final PlaybackCapabilities _capabilities;
  final ConversionChoices _choices;

  /// What the server lets this person do. Without it, everything.
  final UserPolicy? _policy;
  final Logger _logger;

  /// [audioIndex] is the track whose sound is wanted. The server converts nothing before somebody fetches it. Throws
  /// [ServerUnreachable].
  Future<CopyAnswer> ask(BaseItemDto item, MediaSourceInfo file, {int? audioIndex}) async {
    final capabilities = mapCopyCapabilities(_capabilities);
    if (capabilities == null) {
      return _impossible;
    }

    final isVideo = file.videoStream != null;
    final sound = findFirstSound(file, capabilities, choices: _choices, wished: audioIndex);
    final isSoundKept = sound == null || _isSoundKept(sound, capabilities);
    final sounds = [
      for (final track in file.audioStreams)
        if (_isAllowed(isVideo: isVideo, isSoundKept: _isSoundKept(track, capabilities))) track.index!,
    ];
    if (!_isAllowed(isVideo: isVideo, isSoundKept: isSoundKept)) {
      return (copy: null, sounds: sounds, refusal: CopyRefusal.notAllowed);
    }

    final recipe = await _askRecipe(item, file, capabilities, sound: sound);
    if (recipe == null) {
      return _impossible;
    }

    final isPictureKept = _isPictureKept(file, capabilities, recipe);
    return (
      copy: TitleCopy(
        recipe: recipe,
        size: _estimateSize(
          item,
          file,
          isPictureKept: isPictureKept,
          pictureRate: _readRate(recipe, 'VideoBitrate'),
          soundRate: isSoundKept ? sound?.bitRate : _readRate(recipe, 'AudioBitrate'),
        ),
        isPictureKept: isPictureKept,
      ),
      sounds: sounds,
      refusal: null,
    );
  }

  static const CopyAnswer _impossible = (copy: null, sounds: [], refusal: CopyRefusal.impossible);

  bool _isSoundKept(MediaStream sound, PlaybackCapabilities capabilities) =>
      canPlaySound(sound, capabilities, choices: _choices) &&
      capabilities.segmentAudioCodecs.contains(sound.codec?.toLowerCase());

  /// Without the right to convert pictures the server also hands out no pieces of one that stays as it is. Without that
  /// for sound it puts in what the device cannot play.
  bool _isAllowed({required bool isVideo, required bool isSoundKept}) => ![
    _policy?.enablePlaybackRemuxing,
    if (isVideo) _policy?.enableVideoPlaybackTranscoding,
    if (!isSoundKept) _policy?.enableAudioPlaybackTranscoding,
  ].contains(false);

  /// The server converts a picture whose bitrate it does not know, and one with more than it hands out to someone who is
  /// not at home.
  bool _isPictureKept(MediaSourceInfo file, PlaybackCapabilities capabilities, String recipe) {
    final video = file.videoStream;
    final rate = video?.bitRate;
    return video == null ||
        (rate != null &&
            rate <= (_readRate(recipe, 'VideoBitrate') ?? copyBitrate) &&
            capabilities.segmentVideoCodecs.contains(video.codec?.toLowerCase()) &&
            canPlayPicture(file, capabilities, choices: _choices));
  }

  Future<String?> _askRecipe(
    BaseItemDto item,
    MediaSourceInfo file,
    PlaybackCapabilities capabilities, {
    required MediaStream? sound,
  }) async {
    final PlaybackInfoResponse answer;
    try {
      answer = await _client.mediaInfo.getPostedPlaybackInfo(
        itemId: item.id!,
        body: PlaybackInfoDto.of(
          deviceProfile: DeviceProfile({
            ...mapDeviceProfile(
              capabilities,
              maxBitrate: copyBitrate,
              video: file.videoStream,
              audio: sound,
              choices: _choices,
            ).json,
            'MusicStreamingTranscodingBitrate': copiedSongBitrate,
          }),
          maxStreamingBitrate: copyBitrate,
          mediaSourceId: file.id,
          audioStreamIndex: sound?.index,
          subtitleStreamIndex: noSubtitles,
          enableDirectPlay: false,
          enableDirectStream: false,
          enableTranscoding: true,
          allowVideoStreamCopy: true,
          allowAudioStreamCopy: true,
        ),
      );
    } on RequestRejected catch (error) {
      _logger.debug('Nothing can be made of a file: $error');
      return null;
    }

    final address = answer.mediaSources.firstOrNull?.transcodingUrl;
    return address != null && Uri.parse(address).path.endsWith('/$_list') ? _strip(address) : null;
  }

  static const _list = 'master.m3u8';

  /// Of one person, or of this answer. The tag is another one as soon as the server has looked at the file again.
  static const _passing = {'deviceid', 'playsessionid', 'apikey', 'api_key', 'tag'};

  static String _strip(String address) {
    final [path, query] = address.split('?');
    final parts = query.split('&').where((part) => part.isNotEmpty);
    return '$path?${parts.where((part) => !_passing.contains(part.split('=').first.toLowerCase())).join('&')}';
  }

  static int? _readRate(String recipe, String name) => int.tryParse(Uri.parse(recipe).queryParameters[name] ?? '');

  static int _estimateSize(
    BaseItemDto item,
    MediaSourceInfo file, {
    required bool isPictureKept,
    required int? pictureRate,
    required int? soundRate,
  }) {
    final seconds = (file.runTimeTicks ?? item.runTimeTicks ?? 0).ticks.inSeconds;
    if (seconds == 0) {
      return file.size ?? 0;
    }

    int sizeOf(num? rate) => (rate ?? 0) * seconds ~/ 8;
    final whole = file.size ?? sizeOf(file.bitrate);
    final sound = file.audioStreams.where((track) => !(track.isExternal ?? false));
    final picture = max(0, sound.fold(whole, (rest, track) => rest - sizeOf(track.bitRate)));
    return switch (file.videoStream) {
      null => sizeOf(soundRate),
      _ when isPictureKept => picture + sizeOf(soundRate),
      MediaStream(:final width, :final height, :final referenceFrameRate) =>
        [
              picture,
              sizeOf(pictureRate ?? copyBitrate),
              sizeOf((width ?? 0) * (height ?? 0) * (referenceFrameRate ?? 0) * convertedBitsPerPixel),
            ].reduce(min) +
            sizeOf(soundRate),
    };
  }
}

/// The track that a video begins with here: the one that is [wished], or that of the server unless another needs less work.
MediaStream? findFirstSound(
  MediaSourceInfo file,
  PlaybackCapabilities capabilities, {
  required ConversionChoices choices,
  int? wished,
}) {
  final tracks = file.audioStreams;
  MediaStream? find(int? index) => tracks.where((track) => track.index == index).firstOrNull;
  final given = find(wished) ?? find(file.defaultAudioStreamIndex) ?? tracks.firstOrNull;
  if (wished != null && given?.index == wished) {
    return given;
  }

  final untouched = findUntouchedSound(
    file,
    givenIndex: given?.index,
    isPlayedAsIs: (track) => canPlaySound(track, capabilities, choices: choices),
    maxChannels: findMaxChannels(capabilities, choices),
  );
  return find(untouched) ?? given;
}

/// What this device plays of what a server puts into an MP4 that is a whole file in the end. Null when it plays none.
PlaybackCapabilities? mapCopyCapabilities(PlaybackCapabilities capabilities) {
  if (!capabilities.containers.contains(SegmentFormat.fmp4.container)) {
    return null;
  }

  final video = [...capabilities.video.where((support) => _videoInMp4.contains(support.codec))];
  return PlaybackCapabilities(
    containers: capabilities.containers,
    video: [for (final support in video) support.forCopies],
    audioCodecs: capabilities.audioCodecs,
    segmentFormat: SegmentFormat.fmp4,
    // What it converts to stays the same.
    segmentVideoCodecs: [
      ...{...capabilities.segmentVideoCodecs, ...video.map((support) => support.codec)},
    ],
    segmentAudioCodecs: [
      ...{...capabilities.segmentAudioCodecs, ...capabilities.audioCodecs.where(_soundInMp4.contains)},
    ],
    surroundCodec: capabilities.surroundCodec,
    passedOn: capabilities.passedOn,
    maxAudioChannels: capabilities.maxAudioChannels,
    audioContainers: capabilities.audioContainers,
  );
}

const _videoInMp4 = ['h264', 'hevc', 'av1'];

/// Besides what players take in pieces.
const _soundInMp4 = ['flac', 'alac', 'opus'];
