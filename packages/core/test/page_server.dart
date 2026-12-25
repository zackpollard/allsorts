import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../../cast/test/pretended_jellyfin_page.dart';

/// A real server, as Jellyfin's page asks it for films and tells it what plays.
class PageServer implements PretendedJellyfin {
  PageServer({required Uri address, required String token, required String name, required ApiTransport transport})
    : _client = JellyfinClient(
        route: OneAddress(address),
        identity: ClientIdentity(
          client: 'Chromecast',
          version: '1.3.2',
          device: name.replaceAll(RegExp(r'[^\w\s]'), ''),
          deviceId: base64.encode(utf8.encode(name)),
        ),
        transport: transport,
        token: token,
      );

  /// Has everything made anew, as the page has whatever a Chromecast does not read.
  static const _profile = {
    'TranscodingProfiles': [
      {'Type': 'Video', 'Container': 'ts', 'Protocol': 'hls', 'VideoCodec': 'h264', 'AudioCodec': 'aac'},
    ],
  };

  final JellyfinClient _client;

  @override
  Future<Map<String, Object?>> getItem(String id) async => (await _client.library.getItem(itemId: id)).json;

  @override
  Future<PretendedStream> open(
    String id, {
    required int from,
    required int? bitrate,
    String? source,
    int? audio,
    int? subtitle,
  }) async {
    final answer = await _client.send(
      'POST',
      '/Items/$id/PlaybackInfo',
      body: {
        'MaxStreamingBitrate': ?bitrate,
        'StartTimeTicks': from,
        'MediaSourceId': ?source,
        'AudioStreamIndex': ?audio,
        'SubtitleStreamIndex': ?subtitle,
        'DeviceProfile': _profile,
      },
    );
    final chosen = PlaybackInfoResponse(answer! as Map<String, Object?>).mediaSources.first;
    final stream = Uri.parse(chosen.transcodingUrl!);
    int? readTrack(String name) => int.tryParse(stream.queryParameters['${name}StreamIndex'] ?? '');
    return (address: '$stream', source: chosen.id!, audio: readTrack('Audio'), subtitle: readTrack('Subtitle'));
  }

  @override
  Future<void> report(String what, Map<String, Object?> state) =>
      _client.send('POST', '/Sessions/Playing$what', body: state);

  @override
  void close() {}
}
