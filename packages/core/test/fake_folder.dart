import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// Keeps files in memory.
class MemoryFolder implements DownloadFolder {
  final files = <String, Uint8List>{};

  /// What there is room for on this device, with everything that is in the folder.
  int space = 100 * roomToKeep;

  /// The same for another place, where files are put once somebody has chosen it. Null while nobody has.
  int? otherSpace;

  /// Which files are there.
  final elsewhere = <String>{};
  Exception? failure;

  @override
  final away = <String>{};

  /// Whether files go to a card that is not there.
  bool isGone = false;
  bool failReads = false;

  /// For what goes behind what is there already.
  Exception? appendFailure;

  /// What a file waits for before it gets another name or goes.
  Future<void>? Function(String what)? hold;

  /// What was done to it, such as `append song.mp3`.
  final log = <String>[];

  int _countUsed({required bool isElsewhere}) => files.entries
      .where((file) => elsewhere.contains(file.key) == isElsewhere)
      .fold(0, (sum, file) => sum + file.value.length);

  void _note(String what) {
    if (failure case final Exception failure) {
      throw failure;
    }

    log.add(what);
  }

  @override
  Future<Map<String, int>> list() async {
    _note('list');
    return {for (final MapEntry(:key, :value) in files.entries) key: value.length};
  }

  @override
  Future<int?> getSize(String name) async {
    _note('size $name');
    return files[name]?.length;
  }

  @override
  Future<int> getRoom({String? of}) async {
    _note('room');
    if (otherSpace case final int space when !files.containsKey(of) || elsewhere.contains(of)) {
      return space - _countUsed(isElsewhere: true);
    }

    return isGone && !files.containsKey(of) ? throw const PlaceGone() : space - _countUsed(isElsewhere: false);
  }

  @override
  Future<bool> move(String name) async {
    _note('move $name');
    return otherSpace != null && files.containsKey(name) && elsewhere.add(name);
  }

  @override
  Future<Uint8List> read(String name, int start, int end) async {
    _note('read $name');
    if (failReads) {
      throw Exception('cannot read');
    }

    final bytes = files[name]!;
    return Uint8List.sublistView(bytes, start, end.clamp(start, bytes.length));
  }

  @override
  Future<void> write(String name, Uint8List bytes) async {
    _note('write $name');
    files[name] = bytes;
  }

  @override
  Future<void> append(String name, Uint8List bytes) async {
    _note('append $name');
    if (otherSpace != null && !files.containsKey(name)) {
      elsewhere.add(name);
    }
    final isElsewhere = elsewhere.contains(name);
    if (appendFailure case final Exception failure when !isElsewhere) {
      throw failure;
    }

    if (_countUsed(isElsewhere: isElsewhere) + bytes.length > (isElsewhere ? otherSpace! : space)) {
      throw const NoRoomLeft();
    }

    files[name] =
        (BytesBuilder(copy: false)
              ..add(files[name] ?? const [])
              ..add(bytes))
            .takeBytes();
  }

  @override
  Future<void> cut(String name, int size) async {
    _note('cut $name');
    files[name] = files[name]!.sublist(0, size);
  }

  @override
  Future<void> rename(String name, String to) async {
    _note('rename $name');
    await hold?.call('rename');
    files[to] = files.remove(name)!;
    if (elsewhere.remove(name)) {
      elsewhere.add(to);
    }
  }

  @override
  Future<void> delete(String name) async {
    _note('delete $name');
    await hold?.call('delete');
    files.remove(name);
    elsewhere.remove(name);
    away.remove(name);
  }

  @override
  Uri locate(String name) => Uri.file('/kept/$name');
}

/// The folder for as long as one app runs. After that nothing it does comes to an end any more.
class FolderLease implements DownloadFolder {
  FolderLease(this._folder);

  final DownloadFolder _folder;
  bool isOver = false;

  Future<T> _do<T>(Future<T> Function() work) => isOver ? Completer<T>().future : work();

  @override
  Future<Map<String, int>> list() => _do(_folder.list);

  @override
  Set<String> get away => _folder.away;

  @override
  Future<int?> getSize(String name) => _do(() => _folder.getSize(name));

  @override
  Future<int> getRoom({String? of}) => _do(() => _folder.getRoom(of: of));

  @override
  Future<Uint8List> read(String name, int start, int end) => _do(() => _folder.read(name, start, end));

  @override
  Future<void> write(String name, Uint8List bytes) => _do(() => _folder.write(name, bytes));

  @override
  Future<void> append(String name, Uint8List bytes) => _do(() => _folder.append(name, bytes));

  @override
  Future<bool> move(String name) => _do(() => _folder.move(name));

  @override
  Future<void> cut(String name, int size) => _do(() => _folder.cut(name, size));

  @override
  Future<void> rename(String name, String to) => _do(() => _folder.rename(name, to));

  @override
  Future<void> delete(String name) => _do(() => _folder.delete(name));

  @override
  Uri locate(String name) => _folder.locate(name);
}

/// A server with files, by the path they are asked for with.
class FakeSource implements FileSource {
  FakeSource(this.files);

  final Map<String, Uint8List> files;

  /// `start path` of every question.
  final asked = <String>[];

  /// The status for a path, instead of the file.
  final statuses = <String, int>{};

  /// Breaks off once it has sent so many bytes.
  int? cutAfter;

  int? cutFor(String path) => cutAfter;

  /// Sends all of a file whatever it is asked for.
  bool isWhole = false;

  /// Does not say how long files are.
  bool isSilent = false;
  bool isAway = false;

  /// How much comes at a time.
  int chunk = 100;

  /// What each piece waits for.
  Future<void>? Function()? hold;
  int openNow = 0;

  /// The most at the same time so far.
  int busiest = 0;

  @override
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start}) async {
    asked.add('$start ${uri.path}');
    if (isAway) {
      throw const ServerUnreachable('gone');
    }

    final file = files[uri.path];
    final status = statuses[uri.path] ?? (file == null ? 404 : 200);
    if (status != 200) {
      return FileAnswer(statusCode: status);
    }

    final from = isWhole ? 0 : start;
    if (from > file!.length || (from == file.length && from > 0)) {
      return FileAnswer(statusCode: 416, total: file.length);
    }

    return FileAnswer(
      statusCode: from == 0 ? 200 : 206,
      start: from,
      total: isSilent ? null : file.length,
      bytes: _send(file, from, cutFor(uri.path)),
    );
  }

  /// `method path?query` of everything it was told.
  final told = <String>[];

  @override
  Future<void> tell(String method, Uri uri, {required String authorization}) async {
    told.add('$method ${uri.path}?${uri.query}');
    if (isAway) {
      throw const ServerUnreachable('gone');
    }
  }

  Stream<List<int>> _send(Uint8List file, int from, int? cutAfter) async* {
    openNow++;
    busiest = openNow > busiest ? openNow : busiest;
    try {
      final end = cutAfter == null ? file.length : (from + cutAfter).clamp(0, file.length);
      for (var at = from; at < end; at += chunk) {
        await hold?.call();
        yield file.sublist(at, (at + chunk).clamp(at, end));
      }
      if (end < file.length) {
        throw const ServerUnreachable('cut');
      }
    } finally {
      openNow--;
    }
  }
}

/// Bytes that tell where they are from.
Uint8List bytesOf(int length, {int seed = 0}) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) (i * 7 + i ~/ 251 + seed) % 256]);
