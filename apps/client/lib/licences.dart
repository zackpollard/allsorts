import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What every platform ships that Flutter's own list leaves out, and the file with its licence.
const _own = {
  'Atkinson Hyperlegible Next': 'atkinson_hyperlegible_next',
  'Figtree': 'figtree',
  'Material Icons': 'material_icons',
};

/// With those [ofPlatform] that only one platform needs.
Stream<LicenseEntry> readOwnLicences(Map<String, String> ofPlatform) async* {
  for (final MapEntry(key: name, value: file) in {..._own, ...ofPlatform}.entries) {
    yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/licences/$file.txt', cache: false));
  }
}

typedef Licence = ({String name, List<LicenseEntry> texts});

/// Everything inside the app that someone else made, in order of name.
Future<List<Licence>> readLicences() async {
  final texts = <String, List<LicenseEntry>>{};
  await for (final entry in LicenseRegistry.licenses) {
    for (final name in entry.packages) {
      texts.putIfAbsent(name, () => []).add(entry);
    }
  }
  final names = texts.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [for (final name in names) (name: name, texts: texts[name]!)];
}
