import 'dart:io';

import 'package:core/core.dart';

/// What goes into the folder. Written at once, so that it is there whatever happens next.
class Notes implements Logger {
  Notes(this.folder) {
    folder.createSync(recursive: true);
    _said.writeAsStringSync('');
  }

  final Directory folder;
  final _watch = Stopwatch()..start();
  final _secrets = <String>{};
  bool _isEnded = false;
  final about = <String>[];
  final rows = <List<String>>[];
  late final _said = File('${folder.path}/said.txt');

  /// Is never written down.
  void hide(String secret) => _secrets.add(secret);

  /// What still comes after this is not written down.
  void end() => _isEnded = true;

  void say(String who, Object? what) {
    if (_isEnded) {
      return;
    }

    final text = _secrets.fold('$what', (text, secret) => text.replaceAll(secret, '(token)'));
    _said.writeAsStringSync('${_watch.elapsedMilliseconds}  $who  $text\n', mode: FileMode.append);
  }

  @override
  void debug(String message) => say('app', message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) => say('app', '$message: $error');

  File keep(String name, List<int> data) => File('${folder.path}/$name')..writeAsBytesSync(data);

  void write(List<String> row) {
    rows.add(row);
    writeTable();
  }

  void writeTable() {
    final films = [
      for (final row in rows)
        if (row.last.endsWith('.png')) row.last,
    ];
    final lines = [
      '# ${about.isEmpty ? 'A Chromecast' : about.first}',
      for (final line in about.skip(1)) '- $line',
      '',
      '| Step | How it went | What the device said | What the server said | Picture |',
      '| --- | --- | --- | --- | --- |',
      for (final row in rows) '| ${row.map((cell) => cell.replaceAll('|', '/').replaceAll('\n', ' ')).join(' | ')} |',
      '',
      '## What only eyes and ears can tell',
      '1. Did every film have a picture and its sound, and did lips and voices go together?',
      '2. Did "Ready to cast" lie over a film?${films.isEmpty ? '' : ' It would also be on: ${films.join(', ')}.'}',
      '3. Were the subtitles there when they were asked for, and did the TV show its sign for HDR?',
      '4. Is the device as it was before?',
      '',
    ];
    File('${folder.path}/table.md').writeAsStringSync(lines.join('\n'));
  }
}
