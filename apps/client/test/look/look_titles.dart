import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/disk_folder.dart';
import 'package:client/platform/shared/http_file_source.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../harness.dart';

/// Whether the test server is out of reach, for whatever asks it.
class LookLine implements ApiTransport {
  LookLine(this._inner);

  static bool isCut = Platform.environment['AWAY'] == 'yes';

  final ApiTransport _inner;

  static void check() => isCut ? throw const ServerUnreachable('cut') : null;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    check();
    return _inner.send(request);
  }
}

/// The same for pictures.
class LookLinePictures implements PictureStore {
  const LookLinePictures(this._inner);

  final PictureStore _inner;

  @override
  Future<Uint8List> load(Uri uri, {required String serverId, bool isOutside = false, bool isKept = true}) async {
    LookLine.check();
    return _inner.load(uri, serverId: serverId, isOutside: isOutside, isKept: isKept);
  }

  @override
  Future<bool> drop(Uri uri, {required String serverId}) => _inner.drop(uri, serverId: serverId);

  @override
  Future<void> removeServer(String serverId) => _inner.removeServer(serverId);
}

/// Has titles come to a folder on this PC.
class LookTitles extends FakeTitles {
  LookTitles(this._path) {
    Directory(_path).createSync(recursive: true);
    places = [TitlePlace(id: '', path: _path, free: 61000000000, total: 128000000000)];
    if (Platform.environment['CARD'] == 'yes') {
      const card = TitlePlace(
        id: '1A2B',
        path: '/none',
        free: 9000000000,
        total: 32000000000,
        isCard: true,
        name: 'SD card',
      );
      places = [...places, card];
    }
  }

  final String _path;

  @override
  DownloadFolder openFolder({required String Function() findChosen}) =>
      DiskFolder(findPlaces: findPlaces, findChosen: findChosen, measure: (place) async => place.free);

  @override
  Fetcher openFetcher(DownloadFolder folder, {required DateTime Function() now}) => PlainFetcher(
    folder: folder,
    source: _LookSource(),
    logger: MemoryLogger(),
    now: now,
    isLineCostly: () => Platform.environment['COSTLY'] == 'yes',
  );
}

class _LookSource extends HttpFileSource {
  /// How many bytes come in a millisecond.
  final _line = int.tryParse(Platform.environment['LINE'] ?? '');

  @override
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start}) async {
    LookLine.check();
    final FileAnswer(:statusCode, start: from, :total, :bytes) = await super.open(
      uri,
      authorization: authorization,
      start: start,
    );
    return FileAnswer(statusCode: statusCode, start: from, total: total, bytes: _slow(bytes));
  }

  Stream<List<int>> _slow(Stream<List<int>> bytes) async* {
    await for (final block in bytes) {
      LookLine.check();
      if (_line case final int line) {
        await Future<void>.delayed(Duration(milliseconds: block.length ~/ line));
      }
      yield block;
    }
  }
}
