import 'dart:io';

final _total = RegExp(r'^MemTotal:\s+(\d+) kB', multiLine: true);

/// How many bytes of memory the TV has. As few as LG builds when it does not say.
int readMemory({String table = '/proc/meminfo'}) {
  try {
    return int.parse(_total.firstMatch(File(table).readAsStringSync())![1]!) << 10;
  } on FileSystemException {
    return 1 << 30;
  }
}
