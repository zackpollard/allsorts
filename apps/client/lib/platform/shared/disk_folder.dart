import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';

import '../platform.dart';

/// Keeps what people take along on the disk: in the device itself, or on a card where someone wants that. What is written
/// as a whole always stays in the device, so a card that goes takes only files along, and nobody forgets what was on it.
class DiskFolder implements DownloadFolder {
  /// [findPlaces] lists where files can be, the device itself first. [findChosen] is the ID of the place for new ones.
  DiskFolder({
    required Future<List<TitlePlace>> Function() findPlaces,
    required String Function() findChosen,
    required Future<int> Function(TitlePlace place) measure,
  }) : _findPlaces = findPlaces,
       _findChosen = findChosen,
       _measure = measure;

  static const _noRoom = {28, 122};
  static const _tooLarge = 27;

  final Future<List<TitlePlace>> Function() _findPlaces;
  final String Function() _findChosen;
  final Future<int> Function(TitlePlace place) _measure;

  /// As they were when somebody last looked.
  List<TitlePlace> _places = const [];

  static File _in(TitlePlace place, String name) => File('${place.path}/$name');

  File _find(String name) => _in(_findPlace(name) ?? _places.first, name);

  TitlePlace? _findPlace(String? name) =>
      name == null ? null : _places.where((place) => _in(place, name).existsSync()).firstOrNull;

  TitlePlace get _chosen {
    final id = _findChosen();
    return _places.where((place) => place.id == id).firstOrNull ?? (throw const PlaceGone());
  }

  @override
  Future<Map<String, int>> list() async {
    final places = await _findPlaces();
    await Directory(places.first.path).create(recursive: true);
    final files = <String, int>{};
    for (final place in places.reversed) {
      try {
        files.addAll(await _listIn(Directory(place.path)));
      } on FileSystemException {
        if (place == places.first) {
          rethrow;
        }
        // The card has nothing yet, or has just gone.
      }
    }
    _places = places;
    return files;
  }

  static Future<Map<String, int>> _listIn(Directory folder) async => {
    await for (final entry in folder.list())
      if (await entry.stat() case FileStat(type: FileSystemEntityType.file, :final size))
        entry.uri.pathSegments.last: size,
  };

  @override
  Future<int?> getSize(String name) async => switch (await _find(name).stat()) {
    FileStat(type: FileSystemEntityType.file, :final size) => size,
    _ => null,
  };

  @override
  Future<int> getRoom({String? of}) async => _measure(_findPlace(of) ?? _chosen);

  @override
  Future<Uint8List> read(String name, int start, int end) async {
    final file = await _find(name).open();
    try {
      await file.setPosition(start);
      return await file.read(end - start);
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> write(String name, Uint8List bytes) => _guard(() async {
    final file = _in(_places.first, name);
    final fresh = await File('${file.path}.new').writeAsBytes(bytes, flush: true);
    await fresh.rename(file.path);
  });

  @override
  Future<void> append(String name, Uint8List bytes) async {
    final known = _find(name);
    if (known.existsSync()) {
      return _guard(() => known.writeAsBytes(bytes, mode: FileMode.append));
    }

    final place = _chosen;
    await _guard(() async {
      await Directory(place.path).create(recursive: true);
      await _in(place, name).writeAsBytes(bytes, mode: FileMode.append);
    }, place: place);
  }

  @override
  Future<bool> move(String name) async {
    final (from, to) = (_findPlace(name), _chosen);
    if (from == null || from.id == to.id) {
      return false;
    }

    final fresh = File('${_in(to, name).path}.new');
    await _guard(() async {
      await Directory(to.path).create(recursive: true);
      try {
        await _in(from, name).copy(fresh.path);
        await fresh.rename(_in(to, name).path);
      } on FileSystemException {
        await fresh.delete().then<void>((_) {}, onError: (_) {});
        rethrow;
      }
    }, place: to);
    await _in(from, name).delete();
    return true;
  }

  static Future<void> _guard(Future<void> Function() work, {TitlePlace? place}) async {
    try {
      await work();
    } on FileSystemException catch (error) {
      final code = error.osError?.errorCode;
      if (_noRoom.contains(code)) {
        throw const NoRoomLeft();
      }
      if (code == _tooLarge) {
        throw const TooLargeForPlace();
      }
      if (place != null && place.isCard && !Directory(place.path).existsSync()) {
        throw const PlaceGone();
      }

      rethrow;
    }
  }

  @override
  Future<void> cut(String name, int size) => _open(name, (file) => file.truncate(size));

  /// All of it is on the disk before it gets the name of a whole file, or a phone that runs out of power would have one
  /// with holes.
  @override
  Future<void> rename(String name, String to) async {
    await _open(name, (file) => file.flush());
    final file = _find(name);
    await file.rename('${file.parent.path}/$to');
  }

  Future<void> _open(String name, Future<void> Function(RandomAccessFile file) use) async {
    final file = await _find(name).open(mode: FileMode.append);
    try {
      await use(file);
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> delete(String name) async {
    for (final place in _places) {
      try {
        await _in(place, name).delete();
      } on FileSystemException catch (error) {
        if (error is! PathNotFoundException && !place.isCard) {
          rethrow;
        }
        // It was in another place, or nowhere, or it goes with the card.
      }
    }
  }

  @override
  Uri locate(String name) => _find(name).absolute.uri;
}
