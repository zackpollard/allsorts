import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../constants.dart';

/// The licences of mpv and all that came with it, each below where its source is. Nothing where the app was not built with
/// one of its own. The [folder] is made along with the app, from what `tool/build_player.sh` leaves.
Stream<LicenseEntry> readPlayerLicences(Directory folder) async* {
  final sources = File('${folder.path}/sources.txt');
  if (!sources.existsSync()) {
    return;
  }

  final files = folder.listSync();
  for (final line in await sources.readAsLines()) {
    final [name, ...facts] = line.split(' ');
    final licence = File('${folder.path}/$name.txt');
    // What is only needed for building has none here.
    if (!licence.existsSync()) {
      continue;
    }

    final change = files.where((file) => file.path.endsWith('player_$name.patch')).firstOrNull;
    yield LicenseEntryWithLineBreaks(
      [name],
      [
        '$name ${facts.first}, ${facts.last}',
        if (change != null)
          'Changed for $appName, as ${change.path} says. The scripts beside that are how it was built.',
        await licence.readAsString(),
      ].join('\n\n'),
    );
  }
}
