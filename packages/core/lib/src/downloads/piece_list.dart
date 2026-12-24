import 'dart:math';

import '../constants.dart';
import '../playback/growing_list.dart';

/// The pieces that a server offers of a whole video, which it makes when they are asked for.
///
/// Their times are only true where the server has looked for the places at which a video can be cut, as it does with MKV.
/// Otherwise it lists pieces of six seconds, sends longer ones, and is at its end before the list is.
///
/// Where the server does not know how long the video is, it makes all of it at once, and lists what it has so far.
class PieceList {
  /// Throws [FormatException].
  factory PieceList.read(String text, {required Uri of}) {
    final head = _head.firstMatch(text)?[1];
    final pieces = readPieces(text, of: of);
    if (head == null || pieces.isEmpty) {
      throw const FormatException('No list of pieces that belong into an MP4');
    }

    return PieceList._(of, of.resolve(head), pieces, isWhole: isWholeList(text));
  }

  PieceList._(this.uri, this.head, this._pieces, {required this.isWhole});

  static final _head = RegExp('#EXT-X-MAP:URI="([^"]+)"');

  /// Where the list itself is.
  final Uri uri;

  /// Whether no more are added to it.
  final bool isWhole;

  /// What comes before all pieces.
  final Uri head;
  final List<VideoPiece> _pieces;

  int get count => _pieces.length;

  Duration get length => _pieces.last.end;

  /// Those behind the list are called like those in it.
  Uri operator [](int index) {
    final last = _pieces.last.uri;
    return index < count ? _pieces[index].uri : last.replace(path: last.path.replaceFirst(_number, '$index'));
  }

  static final _number = RegExp(r'\d+(?=\.\w+$)');

  /// When the server begins that is asked for this one first. That is never behind the list.
  Duration startOf(int index) => _pieces[min(index, count - 1)].start;

  /// Whether a video may go on at [index] of which there is everything up to [end], when the server began at [first]. Only
  /// from the start on it needs no more pieces than it has listed.
  bool goesOn(int index, {required int first, required Duration end}) =>
      !isWhole || (end < length - unseenEnd && (index < count || (first > 0 && !isGrowingList(uri))));

  /// The piece with the last bit before [moment], or [back] pieces before that one.
  int findBefore(Duration moment, {int back = 0}) {
    final latest = min(_indexAt(moment - pictureOverlap), _indexAt(length - conversionTail));
    return max(0, latest - back);
  }

  int _indexAt(Duration moment) => max(0, _pieces.lastIndexWhere((piece) => piece.start <= moment));
}
