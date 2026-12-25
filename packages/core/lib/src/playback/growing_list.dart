import 'dart:math';

import 'player.dart';

/// One piece of a video, as listed by the server.
class VideoPiece {
  const VideoPiece({required this.start, required this.length, required this.uri});

  final Duration start;
  final Duration length;
  final Uri uri;

  Duration get end => start + length;
}

const _pieceMark = '#EXTINF:';
const _endMark = '#EXT-X-ENDLIST';

/// Whether nothing more will come after what is in this list.
bool isWholeList(String text) => text.contains(_endMark);

Duration _readLength(String entry) {
  final seconds = double.parse(entry.substring(_pieceMark.length).split(',').first);
  return Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round());
}

/// The address [of] a stream lists versions of the video, of which there is only one. Throws [PlayerException].
Uri findPieceList(String text, {required Uri of}) {
  final entry = text.split('\n').map((line) => line.trim()).where((line) => line.isNotEmpty && !line.startsWith('#'));
  return entry.isEmpty ? throw const PlayerException('No video in the list') : of.resolve(entry.first);
}

/// What the server calls its lists: of the versions of a video, of all its pieces, and of the pieces so far. The last one
/// is for what is still being made, and for everything else whose length the server does not know.
const _versionList = 'master.m3u8';
const _pieceList = 'main.m3u8';
const _growingPieceList = 'live.m3u8';

/// Whether the server adds to this list for as long as it is at work on the video.
bool isGrowingList(Uri uri) => uri.pathSegments.lastOrNull == _growingPieceList;

/// Where the pieces of the video at [uri] are listed. The server is only asked when it is not that list itself. Throws
/// [PlayerException].
Future<Uri> askForPieceList(Uri uri, {required PlaylistRelay relay}) async {
  final isPieceList = isGrowingList(uri) || uri.pathSegments.lastOrNull == _pieceList;
  return isPieceList ? uri : findPieceList(await relay.read(uri), of: uri);
}

/// The same without ever asking. What is not a list of versions stays as it is.
Uri skipVersions(Uri uri, {required bool hasLength}) {
  final segments = uri.pathSegments;
  final list = hasLength ? _pieceList : _growingPieceList;
  return segments.lastOrNull == _versionList
      ? uri.replace(pathSegments: [...segments.take(segments.length - 1), list])
      : uri;
}

/// The pieces in the list [of] a whole video.
List<VideoPiece> readPieces(String text, {required Uri of}) {
  final pieces = <VideoPiece>[];
  var length = Duration.zero;
  for (final entry in text.split('\n').map((line) => line.trim())) {
    if (entry.startsWith(_pieceMark)) {
      length = _readLength(entry);
    } else if (entry.isNotEmpty && !entry.startsWith('#')) {
      pieces.add(VideoPiece(start: pieces.lastOrNull?.end ?? Duration.zero, length: length, uri: of.resolve(entry)));
    }
  }
  return pieces;
}

/// The list of all pieces of a finished video, which grows with its length and is large: 2 MB for two hours. So it is only
/// fetched once.
class WholeList {
  /// [text] is what the server says at the address [of] the list.
  WholeList(String text, {required Uri of}) : _uri = of, text = _mapEntries(text, (entry) => '${of.resolve(entry)}');

  WholeList._(this._uri, this.text);

  static final _begin = RegExp('(?<=#EXT-X-MAP:URI=")[^"]+');

  final Uri _uri;

  /// It says where each piece is, wherever the list itself comes from.
  final String text;
  late final List<VideoPiece> pieces = readPieces(text, of: _uri);

  /// The list at the address [of] another quality that the server makes of the same video, without asking for it: all are cut
  /// at the same places, and what is asked for with a list is asked for with each of its pieces. Null when that is not so.
  WholeList? findOther({required Uri of}) {
    final (asked, wanted) = ('?${_uri.query}', '?${of.query}');
    final isAsked = pieces.every((piece) => '?${piece.uri.query}'.startsWith(asked));
    return isAsked && of.replace(query: '') == _uri.replace(query: '')
        ? WholeList._(of, _mapEntries(text, (entry) => entry.replaceFirst(asked, wanted)))
        : null;
  }

  /// Which piece is on at a moment. Negative when there is none.
  int indexAt(Duration moment) => pieces.lastIndexWhere((piece) => piece.start <= moment);

  VideoPiece? pieceAt(Duration moment) => pieces.elementAtOrNull(max(0, indexAt(moment)));

  /// The list from the piece that is on at [from], as if the video began there. Each address in [instead] is replaced.
  String write({Duration from = Duration.zero, Map<Uri, Uri> instead = const {}}) {
    final skipped = max(0, indexAt(from));
    final lines = text.split('\n');
    final begins = lines.indexWhere((line) => line.startsWith(_pieceMark));
    var piece = 0;
    final rest = [
      for (final line in lines.skip(max(0, begins)))
        if (line.startsWith('#') ? piece >= skipped : line.isNotEmpty && piece++ >= skipped)
          line.startsWith('#') ? line : '${instead[pieces[piece - 1].uri] ?? line}',
    ];
    return [...lines.take(max(0, begins)), ...rest].join('\n');
  }

  static String _mapEntries(String text, String Function(String entry) map) => [
    for (final line in text.split('\n').map((line) => line.trim()))
      line.startsWith('#')
          ? line.replaceFirstMapped(_begin, (match) => map(match[0]!))
          : (line.isEmpty ? line : map(line)),
  ].join('\n');
}

/// The pieces the server has made so far of a video that is still being made.
///
/// The server only adds to its list, so reading it again picks up what is new.
class GrowingList {
  GrowingList(this.uri);

  static final _longestMark = RegExp(r'#EXT-X-TARGETDURATION:(\d+)');

  /// Where the list itself is.
  final Uri uri;
  final _pieces = <VideoPiece>[];
  String? _lastName;
  int _lastAt = 0;
  int _longestSeconds = 1;
  Duration? _shortestPiece;
  Duration _longestPiece = Duration.zero;

  /// Nothing more will come.
  bool get isComplete => _isComplete;
  bool _isComplete = false;

  int get count => _pieces.length;

  Duration get length => _pieces.isEmpty ? Duration.zero : _pieces.last.end;

  /// How many bytes the list itself takes.
  int get weight => _weight;
  int _weight = 0;

  /// How many of them came with the last look at it.
  int get lastWeight => _lastWeight;
  int _lastWeight = 0;

  /// How long its longest piece is, in whole seconds.
  Duration get longest => Duration(seconds: _longestSeconds);

  /// How many pieces come at least while the clock goes on by [span], if they are as long as those before.
  int countDue(Duration span) =>
      _longestPiece == Duration.zero ? 0 : span.inMicroseconds ~/ _longestPiece.inMicroseconds;

  Duration get shortestPiece => _shortestPiece ?? Duration.zero;

  /// How much comes at least in that time. Never is more than one piece still on its way.
  Duration growthDue(Duration span) {
    final (pieces, rest) = (shortestPiece * countDue(span), span - _longestPiece);
    return pieces > rest ? pieces : rest;
  }

  /// The pieces that make up the last [span] of it, the newest first.
  Iterable<VideoPiece> newest(Duration span) => _pieces.reversed.takeWhile((piece) => piece.start >= length - span);

  /// Where to read on, instead of reading everything again: the file behind the list, which lies beside the pieces,
  /// and the byte its last entry starts at. Null while there is none.
  ({Uri file, int from})? get rest {
    final segments = _pieces.lastOrNull?.uri.pathSegments;
    return segments == null || segments.length < 2
        ? null
        : (file: _pieces.last.uri.resolve('${segments[segments.length - 2]}.m3u8'), from: _lastAt);
  }

  /// Whether a text read from there goes on where this list ends.
  bool isRest(String text) => _lastName != null && text.startsWith(_lastName!);

  /// Takes in the list, or its [rest], which starts at byte [from].
  void read(String text, {int from = 0}) {
    _weight = from + text.length;
    _lastWeight = text.length;
    _isComplete = isWholeList(text);
    _longestSeconds = max(1, int.parse(_longestMark.firstMatch(text)?[1] ?? '$_longestSeconds'));
    final known = _lastName == null ? -1 : text.lastIndexOf(_lastName!);
    var pieceLength = Duration.zero;
    for (final line in text.substring(known < 0 ? 0 : known + _lastName!.length).split('\n')) {
      final entry = line.trim();
      if (entry.startsWith(_pieceMark)) {
        pieceLength = _readLength(entry);
      } else if (entry.isNotEmpty && !entry.startsWith('#')) {
        _pieces.add(VideoPiece(start: length, length: pieceLength, uri: uri.resolve(entry)));
        _longestSeconds = max(_longestSeconds, (pieceLength.inMilliseconds / Duration.millisecondsPerSecond).round());
        _shortestPiece = _shortestPiece == null || pieceLength < _shortestPiece! ? pieceLength : _shortestPiece;
        _longestPiece = pieceLength > _longestPiece ? pieceLength : _longestPiece;
        _lastName = entry;
      }
    }
    _lastAt = _lastName == null ? 0 : from + text.lastIndexOf(_lastName!);
  }

  Duration startOf(int index) => _pieces.elementAtOrNull(index)?.start ?? length;

  /// The piece that begins closest to a moment.
  int nearest(Duration position) {
    var low = 0;
    var high = _pieces.length - 1;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      final border = _pieces[middle].start + _pieces[middle].length ~/ 2;
      position < border ? high = middle : low = middle + 1;
    }
    return low;
  }

  /// Where a piece begins or ends, as close to a moment as there is one.
  Duration borderNear(Duration moment) {
    final index = nearest(moment);
    final (start, end) = (startOf(index), startOf(index + 1));
    return (end - moment).abs() < (start - moment).abs() ? end : start;
  }

  /// The first place from a moment on where a piece begins, or the end of the last one.
  Duration borderAfter(Duration moment) {
    final index = nearest(moment);
    return startOf(index) < moment ? startOf(index + 1) : startOf(index);
  }

  /// The same video from piece [first] on, for a player. With [limit], the pieces after that are kept back.
  String write({required int first, int? limit}) {
    final pieces = _pieces.skip(first).take(limit ?? _pieces.length);
    final isWhole = first + pieces.length == _pieces.length;
    final text = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:3')
      ..writeln('#EXT-X-TARGETDURATION:$_longestSeconds')
      ..writeln('#EXT-X-MEDIA-SEQUENCE:$first')
      ..writeln('#EXT-X-PLAYLIST-TYPE:EVENT')
      // Players may start near the end of a list that is still growing.
      ..writeln('#EXT-X-START:TIME-OFFSET=0,PRECISE=YES');
    for (final piece in pieces) {
      text
        ..writeln('$_pieceMark${(piece.length.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(6)},')
        ..writeln(piece.uri);
    }
    if (_isComplete && isWhole) {
      text.writeln(_endMark);
    }
    return '$text';
  }
}
