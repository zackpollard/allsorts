import 'dart:io';

import 'package:flutter/foundation.dart';

/// The answers of the system when someone else has the lock: 11 or 13 on Linux, 35 on a Mac and 33 on Windows. Any other
/// means that this disk has no locks.
const _takenCodes = {11, 13, 33, 35};

const _step = Duration(milliseconds: 50);

/// Stays open for as long as the app runs, because the lock ends with it.
final _held = <RandomAccessFile>[];

/// Keeps a second copy of the app away from [folder]. As a rule its window just comes to the front instead, but the
/// system cannot always tell that there is one, and two would overwrite each other's settings. A copy that is just
/// closing has the lock a little longer than its window, and gets [patience] for that.
Future<void> lockFolder(Directory folder, {Duration patience = const Duration(seconds: 5)}) async {
  final file = await File('${folder.path}/lock').open(mode: FileMode.write);
  final waiting = Stopwatch()..start();
  while (true) {
    try {
      await file.lock();
      _held.add(file);
      return;
    } on FileSystemException catch (error) {
      final isTaken = _takenCodes.contains(error.osError?.errorCode);
      if (isTaken && waiting.elapsed < patience) {
        await Future<void>.delayed(_step);
        continue;
      }

      await file.close();
      if (isTaken) {
        throw StateError('It is open already');
      }
      return;
    }
  }
}

/// What otherwise only the end of the app does. Windows removes no folder with a file that is open.
@visibleForTesting
void unlockFolders() {
  for (final file in _held) {
    file.closeSync();
  }
  _held.clear();
}
