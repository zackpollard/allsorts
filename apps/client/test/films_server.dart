import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const alphabet = '#ABCDEFGHIJKLMNOPQRSTUVWXYZ';

/// A library whose films are spread over the alphabet, as many to each letter. Nobody has one with X.
class FilmsServer {
  FilmsServer(this.total);

  final int total;

  int get _perLetter => (total / (alphabet.length - 1)).ceil();

  String _nameOf(int index) {
    final letter = alphabet.replaceFirst('X', '')[index ~/ _perLetter];
    return letter == '#' ? '1$index' : '$letter film $index';
  }

  int startOf(String letter) {
    final before = alphabet.substring(0, alphabet.indexOf(letter)).replaceFirst('X', '');
    return (before.length * _perLetter).clamp(0, total);
  }

  Object? answer(ApiRequest request) {
    final asked = request.uri.queryParameters;
    final start = int.parse(asked['startIndex'] ?? '0');
    final limit = int.parse(asked['limit'] ?? '60');
    final count = switch (asked['nameLessThan']) {
      final String letter => startOf(letter),
      null => total,
    };
    return newPage([
      for (var i = start; i < start + limit && i < count; i++) {'Id': 'm$i', 'Name': _nameOf(i), 'Type': 'Movie'},
    ], total: count);
  }
}
