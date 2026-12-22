import 'dart:math';
import 'dart:typed_data';

/// What subtitles made of pictures show from [start] until the next one, which is nothing when [pictures] is empty.
class PgsCue {
  const PgsCue({
    required this.start,
    required this.width,
    required this.height,
    required this.pictures,
    required this.offset,
    required this.isEntry,
  });

  final Duration start;

  /// Size of the screen that the places of [pictures] are meant for.
  final int width;
  final int height;
  final List<PgsPicture> pictures;

  /// Where it begins in its file.
  final int offset;

  /// Whether it needs nothing from before it, so that reading can begin here.
  final bool isEntry;
}

/// A picture at its place on the screen. It stays packed until someone wants to see it.
class PgsPicture {
  const PgsPicture._(
    this._packed,
    this._colors, {
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required int cutLeft,
    required int cutTop,
  }) : _cutLeft = cutLeft,
       _cutTop = cutTop;

  final _Packed _packed;
  final Uint32List _colors;
  final int left;
  final int top;
  final int width;
  final int height;

  /// How much of the packed picture is left out.
  final int _cutLeft;
  final int _cutTop;

  /// Four bytes for each point, row by row: red, green and blue, already multiplied by the fourth, which says how much
  /// it covers.
  Uint8List unpack() {
    final points = Uint32List(width * height);
    final bytes = _packed.join();
    var at = 0;
    var x = -_cutLeft;
    var y = -_cutTop;
    while (at < bytes.length && y < height) {
      var color = bytes[at++];
      var run = 1;
      if (color == 0) {
        final code = at < bytes.length ? bytes[at++] : 0;
        if (code == 0) {
          x = -_cutLeft;
          y++;
          continue;
        }

        run = code & 0x3f;
        if (code & 0x40 != 0 && at < bytes.length) {
          run = run << 8 | bytes[at++];
        }
        if (code & 0x80 != 0 && at < bytes.length) {
          color = bytes[at++];
        }
      }
      final from = max(0, x);
      final to = min(width, x + run);
      if (y >= 0 && from < to && _colors[color] != 0) {
        points.fillRange(y * width + from, y * width + to, _colors[color]);
      }
      x += run;
    }
    return points.buffer.asUint8List();
  }
}

/// A picture as its file has it, possibly in several parts.
class _Packed {
  _Packed(Uint8List first, {required this.width, required this.height, required int size})
    : _parts = [first],
      _missing = size - first.length;

  final int width;
  final int height;
  final List<Uint8List> _parts;
  int _missing;

  void add(Uint8List part) {
    if (_missing > 0) {
      _parts.add(part);
      _missing -= part.length;
    }
  }

  Uint8List join() => _parts.length == 1
      ? _parts.single
      : _parts.fold(BytesBuilder(copy: false), (all, part) => all..add(part)).takeBytes();
}

typedef _Place = ({int number, int left, int top, ({int left, int top, int width, int height})? cut});

typedef _Composition = ({Duration start, int offset, bool isEntry, int palette, List<_Place> places});

/// Reads the subtitles of Blu-ray discs (PGS), which are pictures.
///
/// A file is a row of segments. A composition says what is on screen from its time on, by the numbers that the
/// segments after it, or earlier ones, gave to pictures and colours. Compositions of one kind start all over. The
/// segments that say which parts of the screen are used are passed over, as in all players: nothing lies outside.
class PgsReader {
  /// [at] is where in the file the first bytes come from. There it has to begin with a segment, unless [isInStep] is
  /// false. Then everything before the first one is passed over.
  PgsReader({int at = 0, this.isInStep = true}) : _offset = at;

  static const headerSize = 13;
  static const _colorsType = 0x14;
  static const _pictureType = 0x15;
  static const _compositionType = 0x16;
  static const _endType = 0x80;
  static const _types = {_colorsType, _pictureType, _compositionType, 0x17, _endType};

  /// What a disc may hold at once. Only broken files have more.
  static const _mostPictures = 64;
  static const _mostPlaces = 2;
  static const _widest = 4096;

  /// Of one picture. That is a whole screen, which takes 8 MB to show.
  static const _mostPoints = 1920 * 1088;

  /// False while looking for the next segment in a file that is broken.
  bool isInStep;
  int _offset;
  Uint8List _rest = Uint8List(0);

  final _pictures = <int, _Packed>{};
  final _palettes = <int, Uint32List>{};
  int _width = 0;
  int _height = 0;
  _Composition? _composition;

  /// Takes the next [bytes] of the file, and returns what is complete with them.
  List<PgsCue> add(Uint8List bytes) {
    final data = _rest.isEmpty
        ? bytes
        : (BytesBuilder(copy: false)
                ..add(_rest)
                ..add(bytes))
              .takeBytes();
    final view = ByteData.sublistView(data);
    final cues = <PgsCue>[];
    var at = 0;
    while (at + headerSize <= data.length) {
      if (!isSegment(data, at)) {
        if (isInStep) {
          isInStep = false;
          _startOver();
        }
        at++;
        continue;
      }

      final end = at + headerSize + view.getUint16(at + 11);
      if (end > data.length) {
        break;
      }

      // Two bytes that look like the beginning of a segment are nothing special in the middle of a picture.
      if (!isInStep && end + headerSize <= data.length && !isSegment(data, end)) {
        at++;
        continue;
      }

      isInStep = true;
      final content = ByteData.sublistView(data, at + headerSize, end);
      switch (data[at + 10]) {
        case _compositionType:
          _readComposition(content, start: _readTime(view.getUint32(at + 2)), offset: _offset + at);
        case _colorsType:
          _readColors(content);
        case _pictureType:
          _readPicture(content);
        case _endType:
          if (_finish() case final PgsCue cue) {
            cues.add(cue);
          }
      }
      at = end;
    }
    _rest = Uint8List.sublistView(data, at);
    _offset += at;
    return cues;
  }

  static bool isSegment(Uint8List data, int at) =>
      at + headerSize <= data.length && data[at] == 0x50 && data[at + 1] == 0x47 && _types.contains(data[at + 10]);

  static Duration _readTime(int clock) => Duration(microseconds: clock * 100 ~/ 9);

  void _startOver() {
    _pictures.clear();
    _palettes.clear();
    _composition = null;
  }

  void _readComposition(ByteData data, {required Duration start, required int offset}) {
    if (data.lengthInBytes < 11) {
      return;
    }

    final isEntry = data.getUint8(7) & 0xc0 != 0;
    if (isEntry) {
      _startOver();
    }
    _width = data.getUint16(0);
    _height = data.getUint16(2);
    final places = <_Place>[];
    var at = 11;
    while (places.length < min(_mostPlaces, data.getUint8(10)) && at + 8 <= data.lengthInBytes) {
      final isCut = data.getUint8(at + 3) & 0x80 != 0 && at + 16 <= data.lengthInBytes;
      places.add((
        number: data.getUint16(at),
        left: data.getUint16(at + 4),
        top: data.getUint16(at + 6),
        cut: isCut
            ? (
                left: data.getUint16(at + 8),
                top: data.getUint16(at + 10),
                width: data.getUint16(at + 12),
                height: data.getUint16(at + 14),
              )
            : null,
      ));
      at += isCut ? 16 : 8;
    }
    _composition = (start: start, offset: offset, isEntry: isEntry, palette: data.getUint8(9), places: places);
  }

  /// Colours that are not named stay as they are. What was read before keeps its own.
  void _readColors(ByteData data) {
    if (data.lengthInBytes < 2) {
      return;
    }

    final number = data.getUint8(0);
    final colors = Uint32List(256)..setAll(0, _palettes[number] ?? const []);
    for (var at = 2; at + 5 <= data.lengthInBytes; at += 5) {
      colors[data.getUint8(at)] = _mix(
        light: data.getUint8(at + 1),
        red: data.getUint8(at + 2),
        blue: data.getUint8(at + 3),
        cover: data.getUint8(at + 4),
      );
    }
    _palettes[number] = colors;
  }

  /// Discs keep colours the way video does, which for small pictures is an older way.
  int _mix({required int light, required int red, required int blue, required int cover}) {
    final isSmall = _height <= 576;
    final bright = (light - 16) * 255 / 219;
    final (redness, blueness) = ((red - 128) * 255 / 224, (blue - 128) * 255 / 224);
    int part(double value) => (value.clamp(0, 255) * cover / 255).round();
    final r = part(bright + (isSmall ? 1.402 : 1.5748) * redness);
    final g = part(bright - (isSmall ? 0.7141 : 0.4681) * redness - (isSmall ? 0.3441 : 0.1873) * blueness);
    final b = part(bright + (isSmall ? 1.772 : 1.8556) * blueness);
    return cover << 24 | b << 16 | g << 8 | r;
  }

  void _readPicture(ByteData data) {
    if (data.lengthInBytes < 4) {
      return;
    }

    final number = data.getUint16(0);
    if (data.getUint8(3) & 0x80 == 0) {
      _pictures[number]?.add(Uint8List.sublistView(data, 4));
      return;
    }

    if (data.lengthInBytes < 11) {
      return;
    }

    if (_pictures.length >= _mostPictures && !_pictures.containsKey(number)) {
      _pictures.remove(_pictures.keys.first);
    }
    // Its size counts the two numbers for its width and height as well.
    final size = data.getUint8(4) << 16 | data.getUint16(5);
    final first = Uint8List.sublistView(data, 11);
    _pictures[number] = _Packed(first, width: data.getUint16(7), height: data.getUint16(9), size: size - 4);
  }

  PgsCue? _finish() {
    final composition = _composition;
    _composition = null;
    if (composition == null) {
      return null;
    }

    final colors = _palettes[composition.palette];
    final isKnown = colors != null && _width <= _widest && _height <= _widest;
    return PgsCue(
      start: composition.start,
      width: _width,
      height: _height,
      offset: composition.offset,
      isEntry: composition.isEntry,
      pictures: [
        if (isKnown)
          for (final place in composition.places) ?_place(place, _pictures[place.number], colors),
      ],
    );
  }

  /// Leaves out what reaches past the edges, of the picture and of the screen.
  PgsPicture? _place(_Place place, _Packed? packed, Uint32List colors) {
    if (packed == null) {
      return null;
    }

    final cut = place.cut ?? (left: 0, top: 0, width: packed.width, height: packed.height);
    final width = min(min(cut.width, packed.width - cut.left), _width - place.left);
    final height = min(min(cut.height, packed.height - cut.top), _height - place.top);
    return width <= 0 || height <= 0 || width * height > _mostPoints
        ? null
        : PgsPicture._(
            packed,
            colors,
            left: place.left,
            top: place.top,
            width: width,
            height: height,
            cutLeft: cut.left,
            cutTop: cut.top,
          );
  }
}
