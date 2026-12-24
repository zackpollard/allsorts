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

  for (final line in await sources.readAsLines()) {
    final [name, ...facts] = line.split(' ');
    final licence = File('${folder.path}/$name.txt');
    // What is only needed for building has none here.
    if (!licence.existsSync()) {
      continue;
    }

    final change = File('${folder.path}/player_$name.patch');
    yield LicenseEntryWithLineBreaks(
      [name],
      [
        '$name ${facts.first}, ${facts.last}',
        if (change.existsSync())
          'Changed for $appName, as ${change.path} says. How it is built is in player.sh beside that.',
        await licence.readAsString(),
      ].join('\n\n'),
    );
  }
}
