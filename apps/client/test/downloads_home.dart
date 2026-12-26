import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../packages/core/test/fake_folder.dart';
import '../../../packages/core/test/fake_pieces.dart';
import 'harness.dart';

/// Someone with a phone, and a server whose titles they can take along.
class DownloadsHome {
  DownloadsHome(
    WidgetTester tester, {
    Map<String, Object?> answers = const {},
    List<Map<String, Object?>> films = const [],
    FakeTitles? titles,
  }) : this._(tester, titles ?? FakeTitles(), {
         for (final item in [...films, for (var i = 0; i < 3; i++) newTitle('film$i'), ..._series(), ..._album()])
           item['Id']! as String: item,
       }, answers);

  DownloadsHome._(WidgetTester tester, this.titles, this.items, Map<String, Object?> answers)
    : ctx = TestContext(tester, {
        for (final MapEntry(key: id, value: item) in items.entries) 'GET /Items/$id': item,
        'GET /Items/Latest': [...items.values.where((item) => item['Type'] == 'Movie')],
        'GET /Items': (ApiRequest request) => _list(items, request.uri),
        'GET /Shows/series/Seasons': newPage([items['season']!]),
        'GET /Shows/series/Episodes': newPage([...items.values.where((item) => item['Type'] == 'Episode')]),
        'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': const <String, Object?>{}},
        ...answers,
      }) {
    ctx.platform.titles = titles;
    for (final item in items.values) {
      for (final file in (item['MediaSources'] as List<Object?>? ?? const []).cast<Map<String, Object?>>()) {
        titles.source.files['/Items/${file['Id']}/Download'] = bytesOf(file['Size']! as int);
      }
    }
  }

  /// The same with a server that also makes others of its videos, and a phone that plays those.
  factory DownloadsHome.converting(
    WidgetTester tester, {
    List<Map<String, Object?>> films = const [],
    Map<String, Object?> policy = const {},
  }) {
    final conversions = FakeConversions();
    final home = DownloadsHome(
      tester,
      films: films,
      titles: FakeTitles(source: conversions),
      answers: {
        'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': policy},
      },
    );
    final versions = _Versions(home.switchedOff);
    for (final MapEntry(key: id, value: item) in home.items.entries) {
      home.ctx.server
        ..answers['POST /Items/$id/PlaybackInfo'] = ((ApiRequest request) => _convert(item, request.body))
        ..files['/videos/$id/master.m3u8'] = versions;
    }
    home.ctx.platform
      ..containers = const ['mkv', 'mp4']
      ..videoCodecs = const ['h264', 'hevc', 'av1'];
    return home;
  }

  /// What it says to a question for something that it has to make.
  static Object _convert(Map<String, Object?> item, Object? question) {
    final {'MediaSourceId': version, 'MaxStreamingBitrate': most as int, 'AudioStreamIndex': sound} =
        question! as Map<String, Object?>;
    final profile = (question as Map<String, Object?>)['DeviceProfile']! as Map<String, Object?>;
    final wish = (profile['TranscodingProfiles']! as List<Object?>).first! as Map<String, Object?>;
    final file = (item['MediaSources']! as List<Object?>).cast<Map<String, Object?>>().firstWhere(
      (file) => file['Id'] == version,
    );
    final address = Uri(
      path: '/videos/${item['Id']}/master.m3u8',
      queryParameters: {
        'MediaSourceId': version,
        'VideoCodec': wish['VideoCodec'],
        'AudioCodec': 'aac',
        if (most < 100000000) 'VideoBitrate': '${most - 8000}',
        'AudioBitrate': '8000',
        'AudioStreamIndex': '$sound',
        if (question['AllowVideoStreamCopy'] == false) 'AllowVideoStreamCopy': 'false',
      },
    );
    return {
      'MediaSources': [
        {...file, 'TranscodingUrl': '$address'},
      ],
    };
  }

  /// Codecs to which it converts nothing, by the will of its owner.
  final switchedOff = <String>{};

  /// What it makes, in the codec that [FakeFilm] says.
  FakeConversions get conversions => titles.source as FakeConversions;

  static const phone = Size(390, 844);
  static const edges = EdgeInsets.only(top: 47, bottom: 34);

  final Map<String, Map<String, Object?>> items;
  final TestContext ctx;
  final FakeTitles titles;

  PersonDownloads get here => ctx.session.here!;

  static Object _list(Map<String, Map<String, Object?>> items, Uri uri) {
    final query = uri.queryParametersAll;
    return newPage([
      ...?query['ids']?.map((id) => items[id]).nonNulls,
      if (query['parentId'] case [final parent]) ...items.values.where((item) => item['AlbumId'] == parent),
    ]);
  }

  static List<Map<String, Object?>> _series() => [
    {'Id': 'series', 'Name': 'Harbour Lights', 'Type': 'Series'},
    {
      'Id': 'season',
      'Name': 'Season 1',
      'Type': 'Season',
      'SeriesId': 'series',
      'SeriesName': 'Harbour Lights',
      'IndexNumber': 1,
      'ChildCount': 2,
    },
    for (var i = 1; i <= 2; i++)
      newTitle(
        'e$i',
        type: 'Episode',
        extra: {
          'SeriesId': 'series',
          'SeriesName': 'Harbour Lights',
          'SeasonId': 'season',
          'ParentIndexNumber': 1,
          'IndexNumber': i,
        },
      ),
  ];

  static List<Map<String, Object?>> _album() => [
    {'Id': 'album', 'Name': 'Small Rooms', 'Type': 'MusicAlbum'},
    for (var i = 1; i <= 2; i++)
      newTitle('song$i', type: 'Audio', extra: {'AlbumId': 'album', 'Album': 'Small Rooms', 'IndexNumber': i}),
  ];

  /// As if these had been taken along before the app began, in this order. Of those in [missing] there is no file yet.
  void have(List<String> ids, {Set<String> missing = const {}, String account = 's1/u1', bool isPaused = false}) {
    for (final (index, id) in ids.indexed) {
      final item = items[id]!;
      final parts = switch (item['Type']) {
        'Season' => items.values.where((other) => other['SeasonId'] == id),
        'MusicAlbum' => items.values.where((other) => other['AlbumId'] == id),
        _ => [item],
      };
      final wish = DownloadWish(
        kind: item['Type'] == 'Season' || item['Type'] == 'MusicAlbum' ? DownloadKind.whole : DownloadKind.title,
        titles: [for (final part in parts) keepFile(BaseItemDto(part), BaseItemDto(part).mediaSources.first)],
        addedAt: DateTime.utc(2014, 1, 1, index),
        holder: parts.first == item ? null : BaseItemDto(item),
        parents: [if (item['SeriesId'] != null) BaseItemDto(items['series']!)],
        isPaused: isPaused,
      );
      final files = titles.folder.files;
      files['wish-${account.replaceAll('/', '-')}-${wish.key}.json'] = utf8.encode(
        jsonEncode({'account': account, 'wish': wish.toJson()}),
      );
      for (final title in wish.titles.where((title) => !missing.contains(title.id))) {
        files[nameOfFile(title, serverId: 's1')] = bytesOf(title.mediaSources.first.size!);
      }
    }
    ctx.platform.store.values['$account/has_downloads'] = 'on';
  }

  Future<void> start({Size phone = phone, double textScale = 1}) async {
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    // What is here is read once the first page is there.
    await ctx.settle(const Duration(seconds: 2));
  }

  /// What is still to come would be tried again for hours.
  Future<void> finish() async {
    await here.removeAll();
    await ctx.finish();
  }
}

/// A title with a file of [size] bytes.
Map<String, Object?> newTitle(
  String id, {
  String? name,
  String type = 'Movie',
  int size = 4000000,
  String codec = 'h264',
  Map<String, Object?> extra = const {},
}) => {
  'Id': id,
  'Name': name ?? 'The ${id[0].toUpperCase()}${id.substring(1)}',
  'Type': type,
  'CanDownload': true,
  'RunTimeTicks': const Duration(minutes: 90).inTicks,
  'MediaSources': [newFile(id, size: size, codec: codec, isHeard: type == 'Audio')],
  ...extra,
};

Map<String, Object?> newFile(
  String id, {
  String? name,
  int size = 4000000,
  String codec = 'h264',
  bool isHeard = false,
}) => {
  'Id': id,
  'Name': name ?? id,
  'Protocol': 'File',
  'Container': 'mkv',
  'Size': size,
  'SupportsDirectPlay': true,
  'DefaultAudioStreamIndex': 1,
  'MediaStreams': [
    if (!isHeard) {'Type': 'Video', 'Index': 0, 'Codec': codec, 'Width': 1920, 'Height': 1080},
    {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'English'},
  ],
};

/// What a server says that it would make of a video: one version, in the first codec that is not switched off.
class _Versions implements FileReader {
  const _Versions(this.switchedOff);

  final Set<String> switchedOff;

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
    final asked = uri.queryParameters;
    final codec = asked['VideoCodec']!.split(',').firstWhere((codec) => !switchedOff.contains(codec));
    final width = int.parse(asked['MaxWidth'] ?? '1920');
    final text =
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=${asked['VideoBitrate'] ?? 1},'
        'CODECS="${const {'h264': 'avc1.64', 'hevc': 'hvc1.1', 'av1': 'av01.0'}[codec]},mp4a.40.2",'
        'RESOLUTION=${width}x${width * 9 ~/ 16}\nmain.m3u8\n';
    return FilePart(bytes: utf8.encode(text), start: 0, total: text.length);
  }
}
