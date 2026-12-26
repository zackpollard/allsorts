import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// A real folder, as an app would have one.
class IoFolder implements DownloadFolder {
  IoFolder(this._folder);

  final Directory _folder;

  File _file(String name) => File('${_folder.path}/$name');

  @override
  Future<Map<String, int>> list() async => {
    await for (final entry in _folder.list())
      if (await entry.stat() case FileStat(type: FileSystemEntityType.file, :final size))
        entry.uri.pathSegments.last: size,
  };

  @override
  final away = const {};

  @override
  Future<int?> getSize(String name) async => switch (await _file(name).stat()) {
    FileStat(type: FileSystemEntityType.file, :final size) => size,
    _ => null,
  };

  /// Nobody runs tests where there is less.
  @override
  Future<int> getRoom({String? of}) async => 10 * roomToKeep;

  @override
  Future<bool> move(String name) async => false;

  @override
  Future<Uint8List> read(String name, int start, int end) async {
    final file = await _file(name).open();
    try {
      await file.setPosition(start);
      return await file.read(end - start);
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> write(String name, Uint8List bytes) async {
    final file = await _file('$name.new').writeAsBytes(bytes, flush: true);
    await file.rename(_file(name).path);
  }

  @override
  Future<void> append(String name, Uint8List bytes) => _file(name).writeAsBytes(bytes, mode: FileMode.append);

  @override
  Future<void> cut(String name, int size) async {
    final file = await _file(name).open(mode: FileMode.append);
    try {
      await file.truncate(size);
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> rename(String name, String to) => _file(name).rename(_file(to).path);

  @override
  Future<void> delete(String name) async {
    if (_file(name).existsSync()) {
      await _file(name).delete();
    }
  }

  @override
  Uri locate(String name) => _file(name).absolute.uri;
}

/// Reads small files whole.
class IoReader implements FileReader {
  IoReader(this._source);

  final FileSource _source;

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
    final answer = await _source.open(uri, authorization: authorization, start: 0);
    final bytes = await answer.bytes
        .fold(BytesBuilder(), (all, block) => all..add(block))
        .then((all) => all.takeBytes());
    if (answer.statusCode != HttpStatus.ok) {
      throw RequestRejected(answer.statusCode, uri.path);
    }

    return FilePart(bytes: bytes, start: 0, total: bytes.length);
  }
}

class IoSource implements FileSource {
  final _http = HttpClient();

  /// Breaks off once it has handed on so many bytes of the files that somebody asked for. From then on the server is away.
  int? cutAfter;

  /// Where each question began.
  final starts = <String>[];

  @override
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start}) async {
    starts.add('$start ${uri.path}');
    _requireLine();
    try {
      final request = await _http.getUrl(uri);
      request.headers
        ..set(HttpHeaders.authorizationHeader, authorization)
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (start > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
      }
      final response = await request.close();
      final range = _range.firstMatch(response.headers.value(HttpHeaders.contentRangeHeader) ?? '');
      final isFile = response.statusCode == HttpStatus.ok || response.statusCode == HttpStatus.partialContent;
      if (!isFile) {
        await response.drain<void>();
      }
      return FileAnswer(
        statusCode: response.statusCode,
        start: int.parse(range?[1] ?? '0'),
        total: range == null ? (response.contentLength < 0 ? null : response.contentLength) : int.parse(range[2]!),
        bytes: isFile
            ? _handOn(response, isCounted: uri.path.endsWith('/Download') || uri.path.contains('/hls1/'))
            : const Stream.empty(),
      );
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    }
  }

  @override
  Future<void> tell(String method, Uri uri, {required String authorization}) async {
    _requireLine();
    try {
      final request = await _http.openUrl(method, uri);
      request.headers.set(HttpHeaders.authorizationHeader, authorization);
      await (await request.close()).drain<void>();
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    }
  }

  static final _range = RegExp(r'bytes (\d+)-\d+/(\d+)');

  void _requireLine() {
    if (cutAfter == 0) {
      throw const ServerUnreachable('cut');
    }
  }

  Stream<List<int>> _handOn(Stream<List<int>> bytes, {required bool isCounted}) async* {
    try {
      await for (final block in bytes) {
        if (cutAfter case final int left when isCounted) {
          if (block.length >= left) {
            cutAfter = 0;
            yield block.sublist(0, left);
            throw const ServerUnreachable('cut');
          }
          cutAfter = left - block.length;
        }
        yield block;
      }
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    }
  }

  void close() {
    cutAfter = 0;
    _http.close(force: true);
  }
}
