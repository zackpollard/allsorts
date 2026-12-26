import 'dart:io';

/// What is on each card, also while that is not in the device. Otherwise nobody would know after a restart that a title is
/// only waiting for its card. It is a file in the device itself, with a line for each. Whoever writes it does so at once, so
/// that two of them never meet.
class CardNotes {
  CardNotes(this._file);

  static const fileName = 'on-cards';

  final File _file;

  /// `<ID of the card>/<name>`.
  final _lines = <String>{};
  bool _isRead = false;
  bool _isSaved = true;

  void read() {
    if (!_isRead && _file.existsSync()) {
      _lines.addAll(_file.readAsLinesSync().where((line) => line.contains('/')));
    }
    _isRead = true;
  }

  /// All that is on the card [id] are these [names].
  void set(String id, Iterable<String> names) {
    final before = {..._lines.where((line) => line.startsWith('$id/'))};
    final now = {for (final name in names) '$id/$name'};
    if (before.length != now.length || !before.containsAll(now)) {
      _lines
        ..removeAll(before)
        ..addAll(now);
      _isSaved = false;
    }
  }

  /// One more is on the card [id]. That is written down at once, because the card may go before anything else happens.
  void add(String id, String name) {
    if (_lines.add('$id/$name')) {
      _file.writeAsStringSync('$id/$name\n', mode: FileMode.append);
    }
  }

  void forget(String name) {
    if (_lines.any((line) => line.endsWith('/$name'))) {
      _lines.removeWhere((line) => line.endsWith('/$name'));
      _isSaved = false;
    }
  }

  /// What is on other cards than those with these [ids].
  Set<String> listOthers(Set<String> ids) => {
    for (final line in _lines)
      if (line.indexOf('/') case final int end when !ids.contains(line.substring(0, end))) line.substring(end + 1),
  };

  void save() {
    if (_isSaved) {
      return;
    }

    File('${_file.path}.new')
      ..writeAsStringSync([for (final line in _lines) '$line\n'].join())
      ..renameSync(_file.path);
    _isSaved = true;
  }
}
