import 'dart:math';

import '../constants.dart';
import '../playback/growing_list.dart';

/// The pieces that a server offers of a whole video, which it makes when they are asked for.
///
/// Their times are only true where the server has looked for the places at which a video can be cut, as it does with MKV.
/// Otherwise it lists pieces of six seconds, sends longer ones, and is at its end before the list is.
class PieceList {
  /// Throws [FormatException].
  factory PieceList.read(String text, {required Uri of}) {
    final head = _head.firstMatch(text)?[1];
    final pieces = readPieces(text, of: of);
    if (head == null || pieces.isEmpty) {
      throw const FormatException('No list of pieces that belong into an MP4');
    }

    return PieceList._(of.resolve(head), pieces);
  }

  PieceList._(this.head, this._pieces);

  static final _head = RegExp('#EXT-X-MAP:URI="([^"]+)"');

  /// What comes before all pieces.
  final Uri head;
  final List<VideoPiece> _pieces;

  int get count => _pieces.length;

  Duration get length => _pieces.last.end;

  Uri operator [](int index) => _pieces[index].uri;

  Duration startOf(int index) => _pieces[index].start;

  /// The piece with the last bit before [moment], or [back] pieces before that one.
  int findBefore(Duration moment, {int back = 0}) {
    final latest = min(_indexAt(moment - pictureOverlap), _indexAt(length - conversionTail));
    return max(0, latest - back);
  }

  int _indexAt(Duration moment) => max(0, _pieces.lastIndexWhere((piece) => piece.start <= moment));
}
