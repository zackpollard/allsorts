import 'dart:convert';
import 'dart:io';

import '../../../packages/cast/lib/cast.dart';
import '../../../packages/jellyfin_api/lib/io.dart';
import '../../../packages/jellyfin_api/lib/jellyfin_api.dart';
import 'notes.dart';
import 'playing.dart';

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

/// A server that tool/test_server made, asked in the name of whoever made it.
class TestServer {
  TestServer._(this._state, this.client, this.outside, this._transport);

  factory TestServer(String folder, {required InternetAddress here}) {
    final state = jsonDecode(File('$folder/server.json').readAsStringSync()) as Json;
    final url = Uri.parse(state['url']! as String);
    final isHere = InternetAddress.tryParse(url.host)?.isLoopback ?? url.host == 'localhost';
    final transport = IoTransport();
    final client = JellyfinClient(
      route: OneAddress(url),
      identity: const ClientIdentity(client: 'cast_try', version: '1', device: 'cast_try', deviceId: 'cast-try'),
      transport: transport,
    );
    return TestServer._(state, client, isHere ? url.replace(host: here.address) : url, transport);
  }

  final Json _state;

  /// Has a token as soon as somebody is signed in.
  JellyfinClient client;
  late final UserDto user;

  /// Where the device finds it.
  final Uri outside;
  final IoTransport _transport;

  /// The sign-ins. They may still be on their way when the walk is told to end.
  Future<void>? _entering;

  /// With a token that only the device has, and at the address that it uses.
  late final JellyfinClient tv;
  bool _hasOwnToken = false;

  /// What the server knew about everything before it was played.
  final _before = <String, UserItemDataDto>{};

  String get about =>
      '${outside.host}:${outside.port}, ${_hasOwnToken ? 'the device has a token of its own' : 'no Quick Connect, so the device has our token'}';

  Future<void> enter(Notes notes) => _entering = _enter(notes);

  Future<void> _enter(Notes notes) async {
    final result = await client.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: _state['username']! as String, pw: _state['password']! as String),
    );
    notes.hide(result.accessToken!);
    client = client.withToken(result.accessToken);
    user = result.user!;
    await _signInTheTv(notes);
  }

  Future<void> _signInTheTv(Notes notes) async {
    final anonymous = JellyfinClient(
      route: OneAddress(outside),
      // The page makes this ID out of the name. Only with the same one does signing out end what the page began.
      identity: ClientIdentity(
        client: 'Chromecast',
        version: '1',
        device: tvName,
        deviceId: base64.encode(utf8.encode(tvName)),
      ),
      transport: _transport,
    );
    try {
      final asked = await anonymous.authentication.initiateQuickConnect();
      await client.authentication.authorizeQuickConnect(code: asked.code!);
      final result = await anonymous.authentication.authenticateWithQuickConnect(
        body: QuickConnectDto.of(secret: asked.secret),
      );
      notes.hide(result.accessToken!);
      tv = anonymous.withToken(result.accessToken);
      _hasOwnToken = true;
    } on RequestRejected {
      tv = anonymous.withToken(client.token);
    }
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
    return ticks == 0 ? 'keeps no place' : 'keeps ${clock(ticks / ticksPerSecond)}';
  }

  /// The device, as the page on it is signed in.
  Future<SessionInfoDto?> findTv() async =>
      (await client.session.getSessions(activeWithinSeconds: 600))
          .where((session) => session.client == 'Chromecast' && session.deviceName == tvName)
          .firstOrNull;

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
      'at ${clock((state?.positionTicks ?? 0) / ticksPerSecond)}',
    ].join(', ');
  }

  /// Nobody has a token of ours any more, and the server knows what it knew before.
  Future<void> leave() async {
    try {
      await _entering;
    } on ApiException {
      // Whoever wanted to enter knows that already.
    }
    if (_hasOwnToken) {
      // First, so that the page changes nothing after this.
      await tv.session.reportSessionEnded();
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
