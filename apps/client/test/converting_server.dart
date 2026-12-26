import 'dart:convert';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _letters = {'h264': 'avc1.640028', 'hevc': 'hvc1.1.4.L150.B0', 'av1': 'av01.0.08M.08'};

/// Has the server of [ctx] make another picture of the titles with these [ids], and say beforehand what that will be, as
/// Jellyfin does: in the first codec that its owner lets it, and with fewer lines where there are few bits.
class ConvertingServer implements FileReader {
  ConvertingServer(this.ctx, List<Map<String, Object?>> titles) {
    for (final title in titles) {
      final id = title['Id']! as String;
      final versions = (title['MediaSources']! as List<Object?>).cast<Map<String, Object?>>();
      ctx.server
        ..answers['POST /Items/$id/PlaybackInfo'] = ((ApiRequest request) => _answer(id, versions, request))
        ..files['/videos/$id/master.m3u8'] = this;
    }
  }

  static const _sound = 200000;

  final TestContext ctx;
  Set<String> switchedOff = {};

  /// How often somebody asked what comes of something.
  int asked = 0;

  Object _answer(String id, List<Map<String, Object?>> versions, ApiRequest request) {
    final question = request.body! as Map<String, Object?>;
    final version = versions.firstWhere((version) => version['Id'] == question['MediaSourceId']);
    final profile = question['DeviceProfile']! as Map<String, Object?>;
    final wish = (profile['TranscodingProfiles']! as List<Object?>).first! as Map<String, Object?>;
    final most = question['MaxStreamingBitrate']! as int;
    final isPlayed = question['EnableDirectPlay'] == true && (version['Bitrate']! as int) <= most;
    return {
      'PlaySessionId': 'p',
      'MediaSources': [
        {
          ...version,
          'SupportsDirectPlay': isPlayed,
          if (!isPlayed)
            'TranscodingUrl':
                '/videos/$id/master.m3u8?VideoCodec=${wish['VideoCodec']}&AudioBitrate=$_sound'
                '&VideoBitrate=${most - _sound}',
        },
      ],
    };
  }

  @override
  bool isHere(Uri uri) => false;

  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) async {
    asked++;
    final query = uri.queryParameters;
    final codec = query['VideoCodec']!.split(',').firstWhere((codec) => !switchedOff.contains(codec));
    final width = int.parse(query['VideoBitrate']!) < 1500000 ? 1280 : int.parse(query['MaxWidth'] ?? '1920');
    final text =
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=${query['VideoBitrate']},'
        'CODECS="${_letters[codec]},mp4a.40.2",RESOLUTION=${width}x${width * 9 ~/ 16}\nmain.m3u8\n';
    return FilePart(bytes: utf8.encode(text), start: 0, total: text.length);
  }
}
