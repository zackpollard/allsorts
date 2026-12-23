import 'dart:ffi';
import 'dart:io';

import '../shared/c_library.dart';

final _setMode = cLibrary.lookupFunction<Int Function(Pointer<Uint8>, Uint32), int Function(Pointer<Uint8>, int)>(
  'chmod',
);

const _ownFile = 0x180; // rw-------
const _ownFolder = 0x1c0; // rwx------

/// Keeps everyone else who uses this computer out of [entity]. Returns false where that cannot be, as on a disk from
/// Windows.
bool closeToOthers(FileSystemEntity entity) =>
    withText(entity.path, (path) => _setMode(path, entity is Directory ? _ownFolder : _ownFile)) == 0;
