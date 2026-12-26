import 'dart:convert';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../beforehand.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../preferences.dart';
import 'capabilities.dart';
import 'conversion_address.dart';
import 'custom_quality.dart';
import 'device_profile.dart';
import 'growing_list.dart';
import 'slow_codecs.dart';
import 'title_copy.dart';
import 'titles_here.dart';
import 'untouched.dart';

/// How far the server may go in converting a video. Playback steps down on failure.
enum Delivery {
  original,
  repackaged,
  converted;

  Delivery? get next => values.elementAtOrNull(index + 1);
}

class PlaybackRequest {
  const PlaybackRequest({
    required this.itemId,
    required this.source,
    required this.audioIndex,
    required this.subtitleIndex,
    required this.maxBitrate,
    required this.delivery,
    this.isForced = false,
    this.kind = MediaType.video,
    this.areSubtitlesDrawnIn = false,
    this.isSoundAlone = false,
    this.custom,
    this.isFromServer = false,
  });

  final String itemId;
  final MediaType kind;
  final MediaSourceInfo source;
  final int? audioIndex;
  final int? subtitleIndex;
  final int maxBitrate;
  final Delivery delivery;

  /// Whether the original file is played even when the server knows better.
  final bool isForced;

  /// Whether the server draws in subtitles of every kind, also those the app could draw.
  final bool areSubtitlesDrawnIn;

  /// Whether nobody gets to see the picture of it. Then [delivery] is how far to go to do without one: the sound by itself,
  /// or beside a picture hardly larger than nothing, or in the end the video as it is.
  final bool isSoundAlone;

  /// What somebody wants the picture to be, as far as that can be had: see [PlaybackPlanner.findCustom]. Null for whatever
  /// the server makes by itself.
  final CustomQuality? custom;

  /// Whether that is wanted from the server although it is on this device as well.
  final bool isFromServer;
}

/// What a server makes for a [PlaybackPlan]: the address that says all about it, and where it lists the versions of that.
/// It keeps the picture when it only puts that into other packaging.
class PlannedConversion {
  const PlannedConversion({required this.address, required this.versions, required this.isPictureKept});

  final ConversionAddress address;
  final Uri versions;
  final bool isPictureKept;
}

class PlaybackPlan {
  const PlaybackPlan({
    required this.uri,
    required this.method,
    required this.playSessionId,
    required this.source,
    this.isHere = false,
    this.isOneWay = false,
    this.copy,
    this.conversion,
  });

  final Uri uri;

  /// Null for a file, and for sound by itself.
  final PlannedConversion? conversion;

  /// Whether that sends everything in one go, so that it takes a new question to get to another place. See [SoundSession].
  final bool isOneWay;

  /// Whether that is a file on this device, which the server has no part in.
  final bool isHere;

  /// What that is instead of [source] itself. It has the sound of one of the tracks only.
  final TitleCopy? copy;
  final PlayMethod method;
  final String? playSessionId;

  /// As the server prepared it. A live one is only complete once it has been opened.
  final MediaSourceInfo source;

  bool get isChannel => source.liveStreamId != null;

  /// Whether the server reads this channel itself and hands it on. Otherwise its converter has a line of its own to
  /// whoever sends it.
  bool get isShared => isChannel && (source.path?.contains('/LiveTv/LiveStreamFiles/') ?? false);
}

class NoPlayableStream implements Exception {
  const NoPlayableStream(this.code);

  final PlaybackErrorCode? code;

  @override
  String toString() => 'No playable stream: ${code?.value ?? 'none offered'}';
}

/// All that the server's answer depends on. The file as it was known is part of it, because a newer one may have taken
/// its place.
typedef _Question = ({Uri server, String itemId, String source, String body});

class PlaybackPlanner {
  static final _random = Random();

  PlaybackPlanner({
    required JellyfinClient client,
    required PlaybackCapabilities Function() findCapabilities,
    DevicePreferences? device,
    UserPolicy? Function()? findPolicy,
    TitlesHere? here,
    DateTime Function()? now,
  }) : _client = client,
       _findCapabilities = findCapabilities,
       _device = device,
       _here = here,
       _findPolicy = findPolicy,
       _early = Beforehand(now: now ?? DateTime.now),
       _foreseen = Beforehand(now: now ?? DateTime.now);

  final JellyfinClient _client;

  /// Asked each time, because what the device can play may change.
  final PlaybackCapabilities Function() _findCapabilities;
  final Beforehand<_Question, PlaybackInfoResponse> _early;

  /// See [foresee]. Kept apart, because someone may look at a film while music plays.
  final Beforehand<_Question, PlaybackInfoResponse> _foreseen;

  /// See [findCustom].
  final slowCodecs = SlowCodecs();

  PlaybackCapabilities get _capabilities => _findCapabilities();

  bool get isGapless => _capabilities.isGapless;

  bool get hasQualities => _capabilities.hasQualities;

  bool get beginsAnywhere => _capabilities.beginsAnywhere;

  bool get stopsForSubtitles => _capabilities.stopsForSubtitles;

  bool get canSeekGrowing => _capabilities.canSeekGrowing;

  int? get piecesAhead => _capabilities.piecesAhead;

  PlayerRoom? get room => _capabilities.room;

  /// Null where nothing can be taken along.
  final TitlesHere? _here;

  /// Without these there are no limits but those of the device.
  final DevicePreferences? _device;

  /// What the server lets this person do. Without it, everything.
  final UserPolicy? Function()? _findPolicy;

  ConversionChoices get _choices => switch (_device) {
    final DevicePreferences device => ConversionChoices.of(device),
    null => const ConversionChoices(),
  };

  /// After a codec that was too slow, the server makes what it does by itself. The one in the settings may be the same, or
  /// even more work.
  ConversionChoices _choicesFor(PlaybackRequest request) => switch (request.custom) {
    final CustomQuality custom => _choices.withCustom(
      custom,
      isServerSlow: slowCodecs.isAnyTooSlow(request.source, custom: custom),
    ),
    null => _choices,
  };

  /// What is wanted already plays as it always does.
  PlaybackCapabilities _capabilitiesFor(PlaybackRequest request) {
    final PlaybackRequest(:custom, :source, :maxBitrate) = request;
    return custom == null || custom.isMetBy(source, mostNow: maxBitrate)
        ? _capabilities
        : _capabilities.forCodec(custom.codec);
  }

  /// Whether the server makes new pictures for this person.
  bool get canConvertPicture => _findPolicy?.call()?.enableVideoPlaybackTranscoding != false;

  /// What the server converts to when nobody asks for anything else.
  String? get usualCodec => _capabilities.segmentVideoCodecs.firstOrNull;

  /// See [PlaybackCapabilities.listCodecs].
  List<String> listCodecs({bool isLive = false}) => _capabilities.listCodecs(isLive: isLive);

  /// What there can be of [wanted] when [file] is watched here. A codec that this device does not play, that no channel comes
  /// in or that was too slow for the server is left to the server. Null for someone whom it converts nothing for.
  CustomQuality? findCustom(CustomQuality? wanted, MediaSourceInfo? file) {
    if (wanted == null || file == null || !canConvertPicture) {
      return null;
    }

    final codec = wanted.codec;
    final isKnown = listCodecs(isLive: file.isInfiniteStream ?? false).contains(codec);
    return codec == null || (isKnown && !slowCodecs.isTooSlow(codec, file, custom: wanted))
        ? wanted
        : wanted.withoutCodec();
  }

  /// Whether the server draws these subtitles into the picture. That goes for all it cannot hand out.
  bool isDrawnIn(MediaStream subtitle) {
    final canDraw = isPgs(subtitle) ? subtitle.supportsExternalStream : subtitle.isTextSubtitleStream;
    return canDraw == false || listDrawnInCodecs(_choices.drawnIn).contains(subtitle.codec?.toLowerCase());
  }

  /// Whether the server can put the picture into a stream of its own without converting it. It cannot with MPEG-2, for
  /// one, which many recordings are in. A file that it would not hand out as it is, such as one with more bits than were
  /// asked for, it converts as well.
  ///
  /// The same goes for a picture whose bitrate it does not know, as in some recordings with an uncommon sound track.
  ///
  /// Someone who may not have the picture converted gets one long stream instead, in which a jump leads nowhere. Without
  /// the right for the sound they get it as it is, also where no stream on this device can have it.
  bool canCopyPicture(MediaSourceInfo version) {
    final policy = _findPolicy?.call();
    final isAllowed = ![
      policy?.enablePlaybackRemuxing,
      policy?.enableVideoPlaybackTranscoding,
      policy?.enableAudioPlaybackTranscoding,
    ].contains(false);
    return isAllowed &&
        (version.supportsDirectPlay ?? false) &&
        version.videoStream?.bitRate != null &&
        _capabilities.segmentVideoCodecs.contains(version.videoStream?.codec?.toLowerCase());
  }

  /// Whether the server leaves the picture of [version] as it is where it may take that many bits a second.
  bool isPictureCopied(MediaSourceInfo version, {required int maxBitrate}) =>
      (version.bitrate ?? 0) <= maxBitrate &&
      _capabilities.segmentVideoCodecs.contains(version.videoStream?.codec?.toLowerCase());

  bool isPlayedAsIs(MediaStream audio) => canPlaySound(audio, _capabilities, choices: _choices);

  /// Whether a title plays from this device, so that the line to the server does not matter. With [version], whether that
  /// one does, as the server has it now.
  bool isHere(String itemId, {MediaSourceInfo? version}) => findFileHere(itemId, version: version) != null;

  /// What this device plays of a title without the server, or of a [version] of it as the server has that now. A copy with
  /// the sound of the track with [audioIndex] goes before others. Null when there is nothing.
  MediaSourceInfo? findFileHere(String itemId, {MediaSourceInfo? version, int? audioIndex}) =>
      switch (_here?.findFile(itemId, version: version?.id, audioIndex: audioIndex)) {
        (:final source, uri: _) when (version == null || _isSameFile(source, version)) && _isPlayable(source) => source,
        _ => null,
      };

  bool _isPlayable(MediaSourceInfo own) =>
      TitleCopy.of(own) != null || canPlayFile(own, _capabilities, choices: _choices);

  /// The copy of [version] that is on this device, with the sound of the track with [audioIndex] if there are several.
  /// Null when there is none, or when that is the file itself.
  TitleCopy? findCopy(String itemId, MediaSourceInfo version, {int? audioIndex}) {
    final own = _here?.findFile(itemId, version: version.id, audioIndex: audioIndex)?.source;
    return own != null && _isSameFile(own, version) ? TitleCopy.of(own) : null;
  }

  /// [item] with the file that is on this device as it was when it came here. The server may have put another one in its
  /// place since, with other tracks. The same where it has not.
  BaseItemDto describeHere(BaseItemDto item) {
    final own = _here?.findFile(item.id!)?.source;
    final isReplaced = own != null && item.mediaSources.any((file) => file.id == own.id && !_isSameFile(file, own));
    return isReplaced
        ? BaseItemDto({
            ...item.json,
            'MediaSources': [for (final file in item.mediaSources) (file.id == own.id ? own : file).json],
          })
        : item;
  }

  static bool _isSameFile(MediaSourceInfo a, MediaSourceInfo b) =>
      a.id == b.id && (a.size == null || b.size == null || a.size == b.size);

  /// The version to start with where nobody chose one: the one that is on this device, if there is one. Null leaves it
  /// to the server.
  MediaSourceInfo? findVersion(BaseItemDto item) {
    final own = findFileHere(item.id!)?.id;
    return item.mediaSources.where((version) => version.id == own).firstOrNull ??
        findUntouchedVersion(item, isShownAsIs: (version) => canPlayPicture(version, _capabilities, choices: _choices));
  }

  /// The same for the sound of a version. [wished] goes before the choice of the server.
  int? findSound(MediaSourceInfo version, {int? wished}) =>
      findUntouchedSound(
        version,
        givenIndex: wished ?? version.defaultAudioStreamIndex,
        isPlayedAsIs: isPlayedAsIs,
        maxChannels: findMaxChannels(_capabilities, _choices),
      ) ??
      wished;

  /// Whether the device plays this kind of sound at all, with however many channels.
  bool knowsSound(MediaStream audio) => isKnownSound(audio, _capabilities);

  /// Has the answer ready for [plan]. The server converts nothing before someone fetches the video.
  void askBeforehand(PlaybackRequest request) {
    if (needsServer(request) && _planSound(request) == null) {
      final spared = _spare(request);
      _early.ask(_describe(spared), () => _ask(spared)).ignore();
    }
  }

  /// What the server would do for [request], for somebody who only wants to know. It says so anew each time.
  Future<PlaybackPlan> look(PlaybackRequest request) async => _read(request, await _ask(request));

  /// Where [plan] will find it, as far as that is a file. What the server makes anew each time has no address yet.
  Future<Uri?> foresee(PlaybackRequest request) async {
    final plan =
        _planHere(request) ?? await _read(request, await _foreseen.ask(_describe(request), () => _ask(request)));
    return plan.method == PlayMethod.directPlay ? plan.uri : null;
  }

  _Question _describe(PlaybackRequest request) => (
    server: _client.baseUrl,
    itemId: request.itemId,
    source: jsonEncode(request.source),
    body: jsonEncode(_mapBody(request)),
  );

  Future<PlaybackInfoResponse> _ask(PlaybackRequest request) =>
      _client.mediaInfo.getPostedPlaybackInfo(itemId: request.itemId, body: _mapBody(request));

  PlaybackInfoDto _mapBody(PlaybackRequest request) {
    final isOriginal = request.delivery == Delivery.original;
    final isCopyAllowed = request.delivery != Delivery.converted;
    return PlaybackInfoDto.of(
      deviceProfile: mapDeviceProfile(
        _capabilitiesFor(request),
        maxBitrate: request.maxBitrate,
        video: request.source.videoStream,
        audio: request.source.audioStreams.where((stream) => stream.index == request.audioIndex).firstOrNull,
        isConverted: !isCopyAllowed,
        isLive: request.source.isInfiniteStream ?? false,
        areSubtitlesDrawnIn: request.areSubtitlesDrawnIn,
        choices: _choicesFor(request),
      ),
      maxStreamingBitrate: request.maxBitrate,
      // The server ignores the track choice, and may promise direct play of
      // audio the device cannot decode, unless the source is named too.
      mediaSourceId: request.source.id,
      audioStreamIndex: request.audioIndex,
      subtitleStreamIndex: request.subtitleIndex ?? noSubtitles,
      enableDirectPlay: isOriginal,
      enableDirectStream: isOriginal,
      enableTranscoding: true,
      allowVideoStreamCopy: isCopyAllowed,
      // Someone who chose a picture has nothing against the sound.
      allowAudioStreamCopy: isCopyAllowed || request.custom != null,
      autoOpenLiveStream: true,
    );
  }

  /// The file itself, when it is on this device and nobody wants it converted.
  PlaybackPlan? _planHere(PlaybackRequest request) {
    final here = _here?.findFile(request.itemId, version: request.source.id, audioIndex: request.audioIndex);
    final isWanted =
        here != null &&
        !request.isFromServer &&
        _isSameFile(here.source, request.source) &&
        request.delivery == Delivery.original &&
        (request.isForced || _isPlayable(here.source));
    return isWanted
        ? PlaybackPlan(
            uri: here.uri,
            method: PlayMethod.directPlay,
            playSessionId: null,
            source: request.source,
            isHere: true,
            copy: TitleCopy.of(here.source),
          )
        : null;
  }

  /// Whether the server draws subtitles into the picture for [request].
  bool _isDrawingWanted(PlaybackRequest request) {
    final subtitle = request.source.subtitleStreams.where((track) => track.index == request.subtitleIndex).firstOrNull;
    return request.areSubtitlesDrawnIn || (subtitle != null && isDrawnIn(subtitle));
  }

  /// Whether [request] is for the sound of a track that is not in the copy here, or that does not play from the file here.
  bool _isSoundMissing(PlaybackRequest request) {
    final PlaybackRequest(:itemId, :source, :audioIndex) = request;
    final copy = findCopy(itemId, source, audioIndex: audioIndex);
    if (audioIndex == null || copy != null) {
      return audioIndex != null && (copy?.audioIndex ?? audioIndex) != audioIndex;
    }

    final track = source.audioStreams.where((track) => track.index == audioIndex).firstOrNull;
    return track != null && !isPlayedAsIs(track);
  }

  /// Whether the server has to do something for [request], or at least is asked to.
  bool needsServer(PlaybackRequest request) =>
      _planHere(request) == null || _isDrawingWanted(request) || _isSoundMissing(request);

  Future<PlaybackPlan> plan(PlaybackRequest request) async {
    final here = _planHere(request);
    if (here != null && !needsServer(request)) {
      return here;
    }

    if (_planSound(request) case final PlaybackPlan sound) {
      return sound;
    }

    try {
      return await _planThere(_spare(request));
    } on Exception {
      if (here == null) {
        rethrow;
      }

      // Better without the subtitles that only the server can draw, or with other sound, than not at all.
      return here;
    }
  }

  /// The sound of a file by itself, which costs the server and the line next to nothing. Null where it cannot be had: the
  /// server is not told which track to take, so that has to be the one its converter takes anyway.
  ///
  /// It could also send this in pieces, but does not get anywhere with files that have subtitles in them (12.4).
  PlaybackPlan? _planSound(PlaybackRequest request) {
    final PlaybackRequest(:itemId, :source, :audioIndex) = request;
    final isWhole = source.protocol == MediaProtocol.file && !(source.isInfiniteStream ?? false);
    final isWanted = audioIndex == null || audioIndex == _findSoundOfItself(source);
    final isAllowed = _findPolicy?.call()?.enableAudioPlaybackTranscoding != false;
    if (!request.isSoundAlone || request.delivery != Delivery.original || !isWhole || !isWanted || !isAllowed) {
      return null;
    }

    // Any name will do for the server, as long as nothing else goes by it.
    final playSessionId = _random.nextInt(1 << 32).toRadixString(16);
    return PlaybackPlan(
      uri: _client.resolveWithToken('/Audio/$itemId/stream.aac', {
        'mediaSourceId': source.id,
        'deviceId': _client.identity.deviceId,
        'playSessionId': playSessionId,
        'audioCodec': 'aac',
        'audioBitRate': min(request.maxBitrate, soundAloneBitrate),
        'maxAudioChannels': soundAloneChannels,
      }),
      method: PlayMethod.transcode,
      playSessionId: playSessionId,
      source: source,
      isOneWay: true,
    );
  }

  /// The track that FFmpeg takes when nobody says which: the one marked as the usual one, or else that with the most
  /// channels, or else the first. Null when that is not known for sure.
  static int? _findSoundOfItself(MediaSourceInfo source) {
    final tracks = source.audioStreams;
    final isUnclear = tracks.any((track) => track.channels == null || (track.isExternal ?? false));
    if (tracks.isEmpty || (tracks.length > 1 && isUnclear)) {
      return null;
    }

    final usual = tracks.where((track) => track.isDefault ?? false);
    return [
      ...usual.isEmpty ? tracks : usual,
    ].reduce((best, track) => (track.channels ?? 0) > (best.channels ?? 0) ? track : best).index;
  }

  /// What to ask for when nobody sees the picture: as little of it as the server can be made to send, and the video as it
  /// is where that did not work out or is not allowed.
  PlaybackRequest _spare(PlaybackRequest request) {
    if (!request.isSoundAlone) {
      return request;
    }

    final canConvert = _findPolicy?.call()?.enableVideoPlaybackTranscoding != false;
    final isTiny = canConvert && request.delivery != Delivery.converted;
    final asItIs = request.source.isInfiniteStream ?? false ? Delivery.repackaged : Delivery.original;
    return PlaybackRequest(
      itemId: request.itemId,
      kind: request.kind,
      source: request.source,
      audioIndex: request.audioIndex,
      subtitleIndex: null,
      maxBitrate: isTiny ? min(request.maxBitrate, qualitySteps.last) : request.maxBitrate,
      delivery: isTiny ? Delivery.converted : asItIs,
      isSoundAlone: true,
    );
  }

  Future<PlaybackPlan> _planThere(PlaybackRequest request) async {
    final question = _describe(request);
    return _read(request, await _foreseen.take(question, () => _early.take(question, () => _ask(request))));
  }

  Future<PlaybackPlan> _read(PlaybackRequest request, PlaybackInfoResponse answer) async {
    final isOriginal = request.delivery == Delivery.original;
    final isCopyAllowed = request.delivery != Delivery.converted;
    final source = answer.mediaSources.firstOrNull;
    if (source == null) {
      throw NoPlayableStream(answer.errorCode);
    }

    if (isOriginal && (request.isForced || (source.supportsDirectPlay ?? false))) {
      final folder = request.kind == MediaType.audio ? 'Audio' : 'Videos';
      return PlaybackPlan(
        uri: _client.resolveWithToken('/$folder/${request.itemId}/stream.${_extension(source)}', {
          'static': true,
          'mediaSourceId': source.id,
          'playSessionId': answer.playSessionId,
          'liveStreamId': source.liveStreamId,
          'tag': source.eTag,
        }),
        method: PlayMethod.directPlay,
        playSessionId: answer.playSessionId,
        source: source,
      );
    }

    final transcodingUrl = source.transcodingUrl;
    if (transcodingUrl == null) {
      // Tuned in to all the same, and nobody else knows.
      if (source.liveStreamId case final String opened) {
        await _client.mediaInfo.closeLiveStream(liveStreamId: opened).onError<Exception>((_, _) {});
      }
      throw NoPlayableStream(answer.errorCode);
    }

    final address = ConversionAddress(transcodingUrl);
    final (capabilities, choices) = (_capabilitiesFor(request), _choicesFor(request));
    final isPictureKept = isCopyAllowed && address.isPictureKept(source, capabilities, choices: choices);
    final largest = isPictureKept ? null : address.findLargest(source, choices: choices);
    final isUnseen = request.isSoundAlone && !isCopyAllowed && source.videoStream != null;
    final uri = _client.resolveWithToken(transcodingUrl, {
      if (largest != null) ...{'MaxWidth': largest.width, 'MaxHeight': largest.height},
      if (isUnseen) ...{'VideoBitrate': unseenPictureBitrate, 'MaxWidth': unseenPictureWidth},
      // While tuning in, the server ignores that copying was ruled out, and would send the same stream again.
      if (source.liveStreamId != null && !isCopyAllowed) ...{
        'allowVideoStreamCopy': false,
        if (request.custom == null) 'allowAudioStreamCopy': false,
      },
      if ((source.isInfiniteStream ?? false) && _mustBeFmp4(isPictureKept ? null : request.custom?.codec, source))
        'SegmentContainer': SegmentFormat.fmp4.container,
    });
    return PlaybackPlan(
      uri: _capabilities.opensPieceLists ? skipVersions(uri, hasLength: source.runTimeTicks != null) : uri,
      method: PlayMethod.transcode,
      playSessionId: answer.playSessionId,
      source: source,
      conversion: PlannedConversion(address: address, versions: uri, isPictureKept: isPictureKept),
    );
  }

  /// Whether a channel that the server would send in TS, as it does with all of them, has to come in fMP4. Players that ask
  /// for that know nothing but H.264 in TS. [madeOf] is the codec that somebody has it converted to.
  bool _mustBeFmp4(String? madeOf, MediaSourceInfo channel) {
    final codec = madeOf ?? channel.videoStream?.codec?.toLowerCase();
    return _capabilities.segmentFormat == SegmentFormat.fmp4 &&
        codec != 'h264' &&
        _capabilities.segmentVideoCodecs.contains(codec);
  }

  /// Containers can be listed as aliases, such as `mov,mp4,m4a`.
  String _extension(MediaSourceInfo source) => (source.container ?? 'mkv').split(',').first;
}
