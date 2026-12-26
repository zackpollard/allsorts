import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'notes.dart';

/// Such as 10:05. The server and the devices do not agree on more than that.
String clock(Duration? place) => place == null
    ? 'nowhere'
    : '${place.inMinutes}:${'${place.inSeconds % Duration.secondsPerMinute}'.padLeft(2, '0')}';

/// The codec with the kind of HDR, the sound and the container of a film, by which it is chosen.
(String?, String?, String?) readKind(BaseItemDto item) {
  final source = item.mediaSources.firstOrNull;
  MediaStream? find(MediaStreamType type) => source?.mediaStreams.where((stream) => stream.type == type).firstOrNull;
  final video = find(MediaStreamType.video);
  return (
    [video?.codec, if (video?.videoRangeType != VideoRangeType.sdr) video?.videoRangeType?.value].nonNulls.join(' '),
    find(MediaStreamType.audio)?.codec,
    source?.container,
  );
}

/// The server knows the device by this name, as the page on it signs in with what it was told.
const tvName = 'Cast try';

/// A title and the server that has it.
typedef Found = ({TestServer server, BaseItemDto item});

/// What the app keeps, for as long as a walk takes.
class _Store implements KeyValueStore {
  final _values = <String, String>{};

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String? value) async => value == null ? _values.remove(key) : _values[key] = value;

  @override
  Future<void> removeAll(String prefix) async => _values.removeWhere((key, _) => key.startsWith(prefix));

  @override
  Future<void> flush() async {}
}

/// The way there until the end. What still asks for something after that is told that nobody answers.
class _Way implements ApiTransport {
  final _inner = IoTransport();
  bool _isClosed = false;

  @override
  Future<ApiResponse> send(ApiRequest request) =>
      _isClosed ? throw const ServerUnreachable('It is over') : _inner.send(request);

  void close() {
    _isClosed = true;
    _inner.close();
  }
}

/// A server that tool/test_server made, asked in the name of whoever made it.
class TestServer {
  TestServer._(this._state, this.client, this._transport, this.notes);

  factory TestServer(String folder, {required Notes notes}) {
    final state = jsonDecode(File('$folder/server.json').readAsStringSync()) as Map<String, Object?>;
    final transport = _Way();
    final client = JellyfinClient(
      route: OneAddress(Uri.parse(state['url']! as String)),
      identity: const ClientIdentity(client: 'cast_try', version: '1', device: 'cast_try', deviceId: 'cast-try'),
      transport: transport,
    );
    return TestServer._(state, client, transport, notes);
  }

  final Map<String, Object?> _state;
  final Notes notes;

  /// Has a token as soon as somebody is signed in.
  JellyfinClient client;
  late final UserDto user;
  late final account = Account(
    serverId: user.serverId!,
    serverName: '',
    userId: user.id!,
    userName: user.name ?? '',
    token: client.token,
  );
  final store = _Store();
  final _Way _transport;

  /// The sign-in. It may still be on its way when the walk is told to end.
  Future<void>? _entering;

  /// What the server knew about everything before it was played.
  final _before = <String, UserItemDataDto>{};

  Future<void> enter() => _entering = _enter();

  Future<void> _enter() async {
    final result = await client.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: _state['username']! as String, pw: _state['password']! as String),
    );
    notes.hide(result.accessToken!);
    client = client.withToken(result.accessToken);
    user = result.user!;
  }

  Future<List<BaseItemDto>> list(List<BaseItemKind> kinds) async {
    final found = await client.library.getItems(
      userId: user.id,
      recursive: true,
      includeItemTypes: kinds,
      fields: [ItemFields.mediaSources],
      sortBy: [ItemSortBy.parentIndexNumber, ItemSortBy.indexNumber, ItemSortBy.sortName],
    );
    return found.items;
  }

  Future<UserItemDataDto?> _findPlace(String item) async {
    try {
      return await client.userData.getItemUserData(userId: user.id, itemId: item);
    } on RequestRejected {
      return null;
    }
  }

  Future<void> remember(String item) async {
    final known = _before.containsKey(item) ? null : await _findPlace(item);
    if (known != null) {
      _before[item] = known;
    }
  }

  Future<String> describePlace(String item) async {
    final ticks = (await _findPlace(item))?.playbackPositionTicks ?? 0;
    return ticks == 0 ? 'keeps no place' : 'keeps ${clock(ticks.ticks)}';
  }

  /// The device, as the page on it is signed in.
  Future<SessionInfoDto?> findTv() async =>
      (await client.session.getSessions(activeWithinSeconds: 600))
          .where((session) => session.client == 'Chromecast' && session.deviceName == tvName)
          .firstOrNull;

  /// Of a conversion that has ended the server still tells everything but the speed.
  Future<bool> isConverting() async => (await findTv())?.transcodingInfo?.framerate != null;

  Future<String> describeTv() async {
    final session = await findTv();
    if (session == null) {
      return 'never heard of the page';
    }
    if (session.nowPlayingItem == null) {
      return 'thinks that nothing plays';
    }

    final (state, converted) = (session.playState, session.transcodingInfo);
    return [
      'page ${session.applicationVersion}',
      state?.playMethod?.value ?? 'does not know how',
      if (converted != null)
        'video ${converted.isVideoDirect ?? false ? 'as it is' : 'to ${converted.videoCodec}'}, '
            'sound ${converted.isAudioDirect ?? false ? 'as it is' : 'to ${converted.audioCodec}'}, '
            '${converted.container}, ${converted.transcodeReasons.map((reason) => reason.value).join(' ')}',
      'at ${clock((state?.positionTicks ?? 0).ticks)}',
    ].join(', ');
  }

  /// Nobody has our token any more, and the server knows what it knew before.
  Future<void> leave() async {
    try {
      await _entering;
    } on ApiException {
      // Whoever wanted to enter knows that already.
    }
    if (client.token != null) {
      // First, so that the page changes nothing after this. It is there still when the device hangs.
      await CastSignIn(client: client, account: account, store: store, logger: notes).end();
    }
    for (final MapEntry(key: item, value: known) in _before.entries) {
      if (known.lastPlayedDate == null) {
        // Only this takes the date away again.
        await client.userData.markUnplayedItem(userId: user.id, itemId: item);
      }
      await client.userData.updateItemUserData(userId: user.id, itemId: item, body: UpdateUserItemDataDto(known.json));
    }
    if (client.token != null) {
      await client.session.reportSessionEnded();
    }
    _transport.close();
  }
}
