import 'dart:convert';

import 'package:cast/cast.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';

/// The channel on which Jellyfin's page for Chromecasts takes what it should do, and says what it does.
const jellyfinNamespace = 'urn:x-cast:com.connectsdk';

/// Everything that is asked of the page. It takes any other word for a wish to play.
enum CastCommand {
  play('PlayNow'),
  addLast('PlayLast'),
  stop('Stop'),
  pause('Pause'),
  unpause('Unpause'),
  seek('Seek'),
  next('NextTrack'),
  previous('PreviousTrack'),

  /// Tells what is on, to whoever asks this last. It changes nothing.
  identify('Identify'),

  /// Makes the page tell what is on also while that loads. It does so after every other word from then on, and the server
  /// hears it as well, with zero for the place of what loads. So this is only for a page that goes.
  repeat('SetRepeatMode');

  const CastCommand(this.word);

  final String word;
}

/// Who asks something of the page, and at which server. It wants to hear all of this with every word.
class CastSender {
  const CastSender({
    required this.server,
    required this.serverId,
    required this.userId,
    required this.token,
    required this.device,
    required this.deviceId,
    required this.bitrate,
  });

  /// As the device reaches it.
  final Uri server;
  final String serverId;
  final String userId;
  final String token;

  /// What the server is to call the device.
  final String device;

  /// What the page calls it there, see [findCastId].
  final String deviceId;

  /// The most that is sent there, in bits per second.
  final int bitrate;

  /// With a [limit] in place of [bitrate].
  Json write(CastCommand command, Json options, {int? limit}) => {
    'command': command.word,
    'options': options,
    'userId': userId,
    'serverId': serverId,
    'serverAddress': '$server',
    'accessToken': token,
    'receiverName': device,
    'maxBitrate': limit ?? bitrate,
  };
}

final _strange = RegExp(r'[^\w\s]|[^\x00-\xff]');

/// What the page makes of the [name] of a device for the server. Null when it finds nothing in it, as in Greek: then the
/// server goes by the token.
String? findCastId(String name) => switch (name.replaceAll(_strange, '')) {
  '' => null,
  final left => base64.encode(latin1.encode(left)),
};

/// So much of [item] as the page needs. It asks the server for the rest, and a long queue would not fit into a message.
Json shortenForCast(BaseItemDto item) => {
  'Id': item.id,
  'Type': ?item.type?.value,
  'MediaType': ?item.mediaType?.value,
  'IsFolder': false,
};

enum CastPhase {
  /// Nothing is on.
  idle,

  /// Something is on that does not move yet, or not any more.
  loading,
  playing,
  paused,
}

/// Why nothing is on any more. Null when the page has not said.
enum CastEnd { finished, stopped, replaced, failed }

/// Where a title stopped that the server was not told about.
class CastStop {
  const CastStop({required this.itemId, required this.place, this.sourceId});

  final String itemId;
  final Duration place;
  final String? sourceId;
}

/// What Jellyfin's page has on, put together from its own words and from those of Google's player in it. The player knows
/// first what happens, and the page what it happens to.
class CastPlaying {
  CastPhase phase = CastPhase.idle;
  CastEnd? end;

  /// Whether the page has said anything at all. It does not hear the first words after its start.
  bool hasSpoken = false;

  /// Counts what the player was given. The same film is another one when it begins anew.
  int? session;
  String? itemId;

  /// Where it is played from. Has the token in it that the page was given.
  String? address;
  String? sourceId;
  int? audioIndex;
  int? subtitleIndex;
  bool canSeek = false;

  /// The texts that the player shows.
  List<int> texts = const [];

  /// What the server converts for it, by its own name for that. Null when it sends the title as it is.
  String? conversion;

  /// Where it began.
  Duration start = Duration.zero;

  /// Where it is. Until it has moved the page only says zero, wherever it begins.
  Duration? place;

  /// Whether the last words told [place].
  bool isPlaceNew = false;

  /// As the page got it from the server, with the tracks of the version that plays.
  BaseItemDto? item;

  /// The words with which the page said no.
  Json? refusal;

  /// What the page told the server in a way that the server does not take.
  CastStop? refusedStop;

  /// Whether we may have missed some of it, so that what is on may have come long ago.
  bool isBehind = true;

  /// Whether the server hears that this is over, from the page or by [refusedStop].
  bool isStopTold = false;

  /// Where the film begins that the server makes for it. The player counts from there.
  Duration _offset = Duration.zero;

  /// Whether nobody knows what is on. The player answers nothing while it loads a film, so whoever finds it silent has to
  /// take it for one that does.
  bool get isSilent => !hasSpoken && phase == CastPhase.loading;

  /// The page was there before us, and has yet to say something. This is what it may have on, as far as anybody knows.
  void assume({String? itemId, String? sourceId, String? conversion, Duration start = Duration.zero}) {
    this
      ..phase = CastPhase.loading
      ..itemId = itemId
      ..sourceId = sourceId
      ..conversion = conversion
      ..start = start;
  }

  /// What the page calls the device at the server. Null when nobody knows.
  String? get deviceId => address == null ? null : Uri.tryParse(address!)?.queryParameters['DeviceId'];

  /// Whether the server did not answer the page.
  bool get isCutOff => refusal?['type'] == 'connectionerror';

  /// Returns whether [message] was about this.
  bool hear(CastMessage message) {
    isPlaceNew = false;
    switch ((message.namespace, message.words)) {
      case (mediaNamespace, {'type': 'MEDIA_STATUS', 'status': final List<Object?> status}):
        final said = status.firstOrNull;
        said is Json ? _hearPlayer(said) : phase = CastPhase.idle;
      case (jellyfinNamespace, {'type': 'error' || 'playbackerror' || 'connectionerror'} && final Json words):
        refusal = words;
      case (jellyfinNamespace, {'data': {'PlayState': final Json state} && final Json data} && final Json words):
        words['type'] == 'playbackstop' ? _hearStop(state) : null;
        _hearPage(state, data['NowPlayingItem']);
      default:
        return false;
    }
    return hasSpoken = true;
  }

  void _hearPlayer(Json said) {
    if (said['mediaSessionId'] case final int session when session != this.session) {
      _begin(session);
    }
    if (said['media'] case {'contentId': final String address, 'customData': final Json about}) {
      _learn(address, about);
    }
    if (said['activeTrackIds'] case final List<Object?> ids) {
      texts = [...ids.whereType<int>()];
    }
    phase = switch (said) {
      // It plays, it says, while it waits for the first of what it was sent to.
      {'playerState': 'PLAYING', 'playbackRate': 0} => CastPhase.loading,
      {'playerState': 'PLAYING'} => CastPhase.playing,
      {'playerState': 'PAUSED'} => CastPhase.paused,
      {'playerState': 'BUFFERING' || 'LOADING'} => CastPhase.loading,
      {'playerState': 'IDLE', 'extendedStatus': {'playerState': 'LOADING'}} => CastPhase.loading,
      {'playerState': 'IDLE'} => CastPhase.idle,
      _ => phase,
    };
    end = switch (said['idleReason']) {
      'FINISHED' => CastEnd.finished,
      'CANCELLED' => CastEnd.stopped,
      'INTERRUPTED' => CastEnd.replaced,
      'ERROR' => CastEnd.failed,
      _ => null,
    };
    if (said case {
      'playerState': final String state,
      'currentTime': final num seconds,
    } when seconds.isFinite && _isPlaceTold(state, seconds)) {
      _put(_offset + Duration(milliseconds: (seconds * Duration.millisecondsPerSecond).round()));
    }
    isBehind = false;
  }

  /// A film that waits for the network says where it is, but one that just came says where it begins in the same way.
  bool _isPlaceTold(String state, num seconds) => switch (state) {
    'PLAYING' || 'PAUSED' => true,
    'BUFFERING' => isBehind && seconds > 0,
    _ => false,
  };

  void _put(Duration place) {
    this.place = place;
    isPlaceNew = true;
  }

  void _begin(int session) {
    this.session = session;
    itemId = address = sourceId = conversion = refusal = null;
    audioIndex = subtitleIndex = null;
    texts = const [];
    isStopTold = false;
    place = item = null;
    start = _offset = Duration.zero;
  }

  void _learn(String address, Json about) {
    this.address = address;
    if (about['itemId'] case final String id) {
      itemId = id;
    }
    start = _ticks(about['startPositionTicks']) ?? start;
    _offset = about['canClientSeek'] == false ? start : Duration.zero;
    canSeek = about['canSeek'] == true;
    conversion = _nameConversion(about['playMethod'], about['playSessionId']);
    _choose(about['mediaSourceId'], about['audioStreamIndex'], about['subtitleStreamIndex']);
  }

  /// At the end of a title the page has forgotten which one that was. When it stops one, the place is sometimes a number
  /// such as 3809467419.9999995, and the server takes only whole ones. It says the same words of a film that goes on.
  void _hearStop(Json state) {
    final CastPlaying(:itemId, :sourceId) = this;
    final ticks = state['PositionTicks'];
    if (itemId == null || ticks is! num || !ticks.isFinite) {
      return;
    }

    final isOver = phase == CastPhase.idle;
    final isRefused = state['ItemId'] == '' || (ticks is! int && isOver);
    if (isRefused) {
      refusedStop = CastStop(itemId: itemId, place: ticks.round().ticks, sourceId: sourceId);
    }
    isStopTold |= isOver || isRefused;
  }

  void _hearPage(Json state, Object? item) {
    // Without a film it says all of this too, with nothing in it.
    if (state case {'ItemId': final String id} when id.isNotEmpty) {
      itemId = id;
      if (state case {'PlayMethod': final Object? method, 'PlaySessionId': final Object? play}) {
        conversion = _nameConversion(method, play);
      }
      canSeek = state['CanSeek'] == true;
      _choose(state['MediaSourceId'], state['AudioStreamIndex'], state['SubtitleStreamIndex']);
      if (_ticks(state['PositionTicks']) case final Duration place
          when phase == CastPhase.playing || phase == CastPhase.paused) {
        _put(place);
      }
      this.item = item is Json && item['Id'] == id ? BaseItemDto(item) : this.item;
    }
  }

  void _choose(Object? source, Object? audio, Object? subtitle) {
    sourceId = source is String ? source : sourceId;
    audioIndex = audio is int ? audio : audioIndex;
    subtitleIndex = subtitle is int ? subtitle : subtitleIndex;
  }

  /// The server ends nothing without a name, and says no to an empty one.
  static String? _nameConversion(Object? method, Object? play) =>
      method == 'Transcode' && play is String && play.isNotEmpty ? play : null;

  static Duration? _ticks(Object? ticks) => ticks is num && ticks.isFinite ? ticks.round().ticks : null;
}
