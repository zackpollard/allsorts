import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../playback/capabilities.dart';
import '../playback/conversion_address.dart';
import '../playback/device_profile.dart';
import '../playback/quality.dart';
import '../playback/quality_forecast.dart';
import '../playback/size_guess.dart';
import '../playback/stream_facts.dart';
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
/// not among them. There can be some without a copy, when the wanted one is none of them. The gaps are between what comes
/// and the quality that was asked for.
typedef CopyAnswer = ({TitleCopy? copy, List<int> sounds, CopyRefusal? refusal, Set<QualityGap> gaps});

/// Asks a server what it would make of files that this device does not play, or that are more than somebody wants. It
/// decides as it does for playing: the picture is taken over whenever this device can show it, and sound that it plays
/// stays as it is.
class CopyMaker {
  const CopyMaker({
    required JellyfinClient client,
    required FileReader files,
    required PlaybackCapabilities capabilities,
    required ConversionChoices choices,
    required UserPolicy? policy,
    required Logger logger,
  }) : _client = client,
       _files = files,
       _capabilities = capabilities,
       _choices = choices,
       _policy = policy,
       _logger = logger;

  final JellyfinClient _client;
  final FileReader _files;
  final PlaybackCapabilities _capabilities;
  final ConversionChoices _choices;

  /// What the server lets this person do. Without it, everything.
  final UserPolicy? _policy;
  final Logger _logger;

  /// [audioIndex] is the track whose sound is wanted, and [quality] is one that [fitQuality] has made fit. The server
  /// converts nothing before somebody fetches it. Throws [ServerUnreachable].
  Future<CopyAnswer> ask(
    BaseItemDto item,
    MediaSourceInfo file, {
    int? audioIndex,
    Quality quality = Quality.best,
  }) async {
    final capabilities = mapCopyCapabilities(_capabilities);
    if (capabilities == null) {
      return _refuse(CopyRefusal.impossible);
    }

    final codec = quality.custom?.codec;
    final isPlayed = codec == null || capabilities.listCodecs().contains(codec);
    final possible = isPlayed ? quality : Quality.custom(quality.custom!.withoutCodec());
    final custom = possible.custom;
    final isCopyAllowed = custom == null || custom.isMetBy(file);
    final choices = custom == null ? _choices : _choices.withCustom(custom);
    final isVideo = file.videoStream != null;
    // What a video takes is a matter of its picture.
    bool isKept(MediaStream track) => _isSoundKept(track, capabilities) && (isVideo || possible.isMetBy(file));
    final sound = findFirstSound(file, capabilities, choices: choices, wished: audioIndex);
    final isSoundKept = sound == null || isKept(sound);
    final sounds = [
      for (final track in file.audioStreams)
        if (_isAllowed(isVideo: isVideo, isSoundKept: isKept(track))) track.index!,
    ];
    if (!_isAllowed(isVideo: isVideo, isSoundKept: isSoundKept)) {
      return _refuse(CopyRefusal.notAllowed, sounds: sounds);
    }

    final address = await _askAddress(
      item,
      file,
      capabilities,
      sound: sound,
      choices: choices,
      most: possible.most,
      isCopyAllowed: isCopyAllowed,
    );
    if (address == null) {
      return _refuse(CopyRefusal.impossible);
    }

    final isPictureKept = isCopyAllowed && address.isPictureKept(file, capabilities, choices: choices);
    final largest = isPictureKept ? null : address.findLargest(file, choices: choices);
    final recipe = _writeRecipe(address, largest: largest);
    final isConverted = isVideo ? !isPictureKept : !isSoundKept;
    final made = switch (isConverted && quality != Quality.best) {
      false => null,
      true when isVideo => await _readVersions(recipe),
      // Nobody can switch off a codec for sound, so there is nothing to ask.
      true => StreamFacts(codec: address.audioCodec, bitrate: address.audioBitrate),
    };
    final soundRates = [
      isSoundKept ? sound?.bitRate : address.audioBitrate,
      // Whoever allows a picture few bits gets fewer of the sound as well.
      if (quality.most != null) address.audioBitrate,
    ];
    final length = (file.runTimeTicks ?? item.runTimeTicks ?? 0).ticks;
    final size = guessSize(
      file,
      length: length,
      isPictureKept: isPictureKept,
      pictureRate: address.videoBitrate,
      soundRate: soundRates.nonNulls.fold(null, (least, rate) => min(least ?? rate, rate)),
      promised: made,
    );
    return (
      copy: TitleCopy(
        recipe: recipe,
        size: size,
        isPictureKept: isPictureKept,
        quality: quality,
        promised: made?.withBitrate(findRate(size, length) ?? made.bitrate),
      ),
      sounds: sounds,
      refusal: null,
      gaps: {
        if (!isPlayed) QualityGap.codecNotPlayed,
        ...findGaps(possible, file, facts: made),
      },
    );
  }

  static CopyAnswer _refuse(CopyRefusal refusal, {List<int> sounds = const []}) => (
    copy: null,
    sounds: sounds,
    refusal: refusal,
    gaps: {
      switch (refusal) {
        CopyRefusal.notAllowed => QualityGap.notAllowed,
        CopyRefusal.impossible => QualityGap.impossible,
      },
    },
  );

  /// Null when the server does not say.
  Future<StreamFacts?> _readVersions(String recipe) async {
    try {
      final uri = _client.resolve(recipe, {'DeviceId': _client.identity.deviceId});
      return await readVersions(uri, files: _files, authorization: _client.authorization);
    } on RequestRejected catch (error) {
      _logger.debug('The server does not say what it would make: $error');
      return null;
    }
  }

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

  Future<ConversionAddress?> _askAddress(
    BaseItemDto item,
    MediaSourceInfo file,
    PlaybackCapabilities capabilities, {
    required MediaStream? sound,
    required ConversionChoices choices,
    required int? most,
    required bool isCopyAllowed,
  }) async {
    final PlaybackInfoResponse answer;
    try {
      answer = await _client.mediaInfo.getPostedPlaybackInfo(
        itemId: item.id!,
        body: PlaybackInfoDto.of(
          deviceProfile: DeviceProfile({
            ...mapDeviceProfile(
              capabilities,
              maxBitrate: most ?? copyBitrate,
              video: file.videoStream,
              audio: sound,
              choices: choices,
            ).json,
            'MusicStreamingTranscodingBitrate': most ?? copiedSongBitrate,
          }),
          maxStreamingBitrate: most ?? copyBitrate,
          mediaSourceId: file.id,
          audioStreamIndex: sound?.index,
          subtitleStreamIndex: noSubtitles,
          enableDirectPlay: false,
          enableDirectStream: false,
          enableTranscoding: true,
          allowVideoStreamCopy: isCopyAllowed,
          allowAudioStreamCopy: true,
        ),
      );
    } on RequestRejected catch (error) {
      _logger.debug('Nothing can be made of a file: $error');
      return null;
    }

    final address = answer.mediaSources.firstOrNull?.transcodingUrl;
    return address != null && Uri.parse(address).path.endsWith('/$_list') ? ConversionAddress(address) : null;
  }

  static const _list = 'master.m3u8';

  /// Of one person, or of this answer. The tag is another one as soon as the server has looked at the file again.
  static const _passing = {'deviceid', 'playsessionid', 'apikey', 'api_key', 'tag'};
  static const _size = {'maxwidth', 'maxheight'};

  static String _writeRecipe(ConversionAddress address, {required ScreenSize? largest}) {
    final [path, query] = address.text.split('?');
    final left = {..._passing, if (largest != null) ..._size};
    final parts = query.split('&').where((part) => part.isNotEmpty);
    return '$path?${[
      ...parts.where((part) => !left.contains(part.split('=').first.toLowerCase())),
      if (largest != null) ...['MaxWidth=${largest.width}', 'MaxHeight=${largest.height}'],
    ].join('&')}';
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
