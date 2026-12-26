import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../language/language_codes.dart';
import '../library/item_facts.dart';
import 'device_profile.dart';
import 'pgs_reader.dart';
import 'pgs_subtitles.dart';
import 'subtitles.dart';

/// What subtitles are made of.
enum SubtitleKind {
  /// Words, with the codes that SRT and VTT have for italics and colours.
  text,

  /// Lines in ASS or SSA.
  styled,

  /// The pictures of Blu-ray discs (PGS).
  pictures;

  static SubtitleKind? of(MediaStream stream) => switch (stream) {
    _ when isPgs(stream) => pictures,
    _ when isStyled(stream) => styled,
    _ when stream.isTextSubtitleStream ?? false => text,
    _ => null,
  };
}

/// Subtitles that a player finds in the file it plays. The [kind] is null for those that it cannot hand out.
typedef InnerTrack = ({SubtitleKind? kind, String? language});

/// A piece of the subtitles in a file, as a player hands it out while it reads on.
sealed class InnerPiece {
  const InnerPiece();
}

/// All that stands before the lines of styled subtitles in a file of their own. Those begin with it, and no others have it.
class InnerHeader extends InnerPiece {
  const InnerHeader(this.text);

  final String text;
}

/// The player has gone to another place. What was read before may end long before that, and what comes next may be known
/// already.
class InnerJump extends InnerPiece {
  const InnerJump(this.to);

  final Duration to;
}

/// Some of what comes next is missing, because the player read it before somebody wanted it and could not keep it.
class InnerGap extends InnerPiece {
  const InnerGap();
}

/// Something to show from one moment on.
class InnerCue extends InnerPiece {
  const InnerCue({required this.start, this.end, this.text = '', this.picture});

  final Duration start;

  /// Null when it stays until the next one comes.
  final Duration? end;

  /// Of styled subtitles all fields of a line without its times, behind the place that the line has in the file it was
  /// made from. Matroska has them so.
  final String text;

  /// What a disc has for one moment, each part of it without the clock at its front.
  final Uint8List? picture;
}

/// Which of the subtitles that a player has [listed] is the one the server knows by [index]. Null when it is not among
/// them, or when the two do not agree on what is in the file.
int? findInner(List<InnerTrack> listed, MediaSourceInfo source, int index) {
  final inside = source.subtitleStreams.where((stream) => !(stream.isExternal ?? false)).toList();
  bool isSame(MediaStream stream, InnerTrack track) {
    final (known, found) = (shortLanguage(stream.language), shortLanguage(track.language));
    final isKind = track.kind == null || SubtitleKind.of(stream) == track.kind;
    return isKind && (known == null || found == null || known == found);
  }

  final all = [...listed.indexed];
  // Some players leave out what they do not know.
  for (final (known, found) in [
    (inside, all),
    ([...inside.where((stream) => SubtitleKind.of(stream) != null)], [...all.where((entry) => entry.$2.kind != null)]),
  ]) {
    final at = known.indexWhere((stream) => stream.index == index);
    if (at >= 0 && known.length == found.length && found[at].$2.kind != null) {
      final isAlike = known.indexed.every((entry) => isSame(entry.$2, found[entry.$1].$2));
      return isAlike ? found[at].$1 : null;
    }
  }
  return null;
}

/// Subtitles made of words, as they come out of the file that plays.
class InnerWords extends Subtitles {
  InnerWords({required this.isStyled}) : super(const []);

  /// Whether only the words of styled lines are wanted.
  final bool isStyled;

  /// The last one, while it waits to hear how long it stays.
  SubtitleCue? _open;

  void addAll(List<InnerPiece> pieces) {
    final come = <SubtitleCue>[];
    for (final cue in pieces) {
      final open = _open;
      _open = null;
      if (cue is! InnerCue) {
        continue;
      }

      if (open != null) {
        come.add(SubtitleCue(start: open.start, end: cue.start, text: open.text));
      }
      final words = SubtitleCue(
        start: cue.start,
        end: cue.end ?? cue.start + openCueLength,
        text: isStyled ? wordsOf(cue.text) : cue.text,
      );
      if (words.text.isNotEmpty) {
        come.add(words);
        _open = cue.end == null ? words : null;
      }
    }
    add(come);
  }

  static final _fields = RegExp('^(?:[^,]*,){8}');

  /// The last field of a styled line.
  static String wordsOf(String line) => line.substring(_fields.matchAsPrefix(line)?.end ?? line.length);
}

/// Subtitles made of pictures, as they come out of the file that plays.
class InnerPictures implements PictureSubtitles {
  final _cues = <PgsCue>[];
  PgsReader _reader = PgsReader();

  @override
  PgsCue? at(Duration moment) => _cues.reversed.where((cue) => cue.start <= moment).firstOrNull;

  @override
  Duration? changeAfter(Duration moment) => _cues.where((cue) => cue.start > moment).firstOrNull?.start;

  /// Of those that came long before [moment] none are kept.
  void addAll(List<InnerPiece> pieces, {required Duration moment}) {
    for (final piece in pieces) {
      switch (piece) {
        case InnerJump(:final to):
          _startOver(to);
        case InnerCue(:final start, :final Uint8List picture):
          for (final cue in _reader.add(_wrap(picture, start))) {
            _cues
              ..removeWhere((known) => known.start >= cue.start)
              ..add(cue);
          }
        case _:
      }
    }
    final first = _cues.lastIndexWhere((cue) => cue.start <= moment - pgsKept);
    if (first > 0) {
      _cues.removeRange(0, first);
    }
  }

  /// Everything from a moment on comes again. Where nothing was known of the time before it, nobody can say for how long the
  /// last picture stayed.
  void _startOver(Duration from) {
    final isKnown = _cues.isNotEmpty && _cues.last.start >= from;
    _cues.removeWhere((cue) => cue.start >= from);
    while (!isKnown && _cues.isNotEmpty && _cues.last.pictures.isNotEmpty) {
      _cues.removeLast();
    }
    _reader = PgsReader();
  }

  /// Gives each part the front that it has in a file of its own.
  static Uint8List _wrap(Uint8List parts, Duration start) {
    const own = 3;
    const added = PgsReader.headerSize - own;
    final view = ByteData.sublistView(parts);
    final front = ByteData(added)
      ..setUint8(0, 0x50)
      ..setUint8(1, 0x47)
      ..setUint32(2, start.inMicroseconds * 9 ~/ 100);
    final file = BytesBuilder(copy: false);
    var at = 0;
    while (at + own <= parts.length) {
      final end = at + own + view.getUint16(at + 1);
      if (end > parts.length) {
        break;
      }

      file
        ..add(front.buffer.asUint8List())
        ..add(Uint8List.sublistView(parts, at, end));
      at = end;
    }
    return file.takeBytes();
  }
}
