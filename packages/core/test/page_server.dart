import 'dart:convert';
import 'dart:io';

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
          deviceId: base64.encode(latin1.encode(name.replaceAll(RegExp(r'[^\w\s]'), ''))),
        ),
        transport: transport,
        token: token,
      );

  /// Has everything made anew, as the page has whatever a Chromecast does not read.
  static const _profile = {
    'TranscodingProfiles': [
      {'Type': 'Video', 'Container': 'mp4', 'Protocol': 'hls', 'VideoCodec': 'h264', 'AudioCodec': 'aac'},
    ],
  };

  final JellyfinClient _client;
  final _http = HttpClient();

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
    final PlaybackInfoResponse(:mediaSources, :playSessionId) = PlaybackInfoResponse(answer! as Map<String, Object?>);
    final chosen = mediaSources.first;
    final (address, version, run) = (chosen.transcodingUrl, chosen.id!, playSessionId!);
    if (address == null) {
      // A song goes there as it is, and the server names no address for that.
      return (address: '/Audio/$id/universal', source: version, run: run, audio: 0, subtitle: null);
    }

    final tracks = Uri.parse(address).queryParameters;
    int? readTrack(String name) => int.tryParse(tracks['${name}StreamIndex'] ?? '');
    return (
      address: address,
      source: version,
      run: run,
      audio: readTrack('Audio'),
      // The address says nothing of none, and the page knows what it asked for.
      subtitle: readTrack('Subtitle') ?? subtitle,
    );
  }

  /// Fetches the first part of the film from there on, for which the server begins to convert it. Google's player asks for
  /// the beginning of the file at the same time.
  @override
  Future<void> load(PretendedStream stream, {required double from}) async {
    if (!stream.address.contains('.m3u8')) {
      return;
    }

    final list = await _fetchList(_client.baseUrl.resolve(stream.address));
    final parts = await _fetchList(list.addresses.first);
    var end = 0.0;
    final part = parts.lengths.indexWhere((length) => (end += length) > from);
    await Future.wait([
      if (parts.beginning case final Uri beginning) _fetch(beginning),
      _fetch(parts.addresses[part < 0 ? parts.addresses.length - 1 : part]),
    ]);
  }

  /// All that a list names, with how long each of it takes where the list says so.
  Future<({Uri? beginning, List<Uri> addresses, List<double> lengths})> _fetchList(Uri address) async {
    final lines = const LineSplitter().convert(utf8.decode(await _fetch(address)));
    final beginning = lines.map(RegExp('^#EXT-X-MAP:URI="([^"]+)"').firstMatch).nonNulls.firstOrNull;
    return (
      beginning: beginning == null ? null : address.resolve(beginning[1]!),
      addresses: [
        for (final line in lines)
          if (line.isNotEmpty && !line.startsWith('#')) address.resolve(line),
      ],
      lengths: [
        for (final line in lines)
          if (RegExp(r'^#EXTINF:([\d.]+)').firstMatch(line) case final Match found) double.parse(found[1]!),
      ],
    );
  }

  Future<List<int>> _fetch(Uri address) async {
    // On a line of its own, as one that the server has closed meanwhile would fail here.
    final request = await _http.getUrl(address)
      ..persistentConnection = false;
    final response = await request.close();
    final data = [for (final part in await response.toList()) ...part];
    return response.statusCode == HttpStatus.ok ? data : throw HttpException('${response.statusCode}', uri: address);
  }

  @override
  Future<void> report(String what, Map<String, Object?> state) =>
      _client.send('POST', '/Sessions/Playing$what', body: state);

  @override
  void close() => _http.close(force: true);
}
