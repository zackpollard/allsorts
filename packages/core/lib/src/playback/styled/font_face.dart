import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'styled_file.dart';

/// Where a line through or under letters lies. Everything counts in heights of the letters, downwards from their foot.
typedef FontStroke = ({double top, double thickness});

/// One face of a font file, such as the italic one, by what the file says about itself.
class FontFace {
  FontFace._({
    required this.id,
    required this.families,
    required this.fullNames,
    required this.postScriptName,
    required this.weight,
    required this.isBold,
    required this.isItalic,
    required this.isPostScript,
    required this.isSymbol,
    required this.reach,
    required this.cellFoot,
    required this.underline,
    required this.strikeThrough,
    required this.size,
    required _Tables tables,
  }) : _tables = tables;

  /// All faces of a file, which is none when it cannot be read.
  static List<FontFace> readAll(Uint8List bytes) {
    try {
      return [
        for (final start in _findStarts(bytes))
          if (_Tables.read(bytes, start) case final _Tables tables) _Describer(tables).describe(),
      ];
    } on RangeError {
      return const [];
    }
  }

  /// The same for the same font, wherever it comes from.
  final String id;

  /// In small letters.
  final Set<String> families;
  final Set<String> fullNames;
  final String? postScriptName;

  /// From 100 for thin to 900 for heavy.
  final int weight;
  final bool isBold;
  final bool isItalic;

  /// Whether its curves are of the kind that PostScript has.
  final bool isPostScript;

  /// Whether it holds signs in place of letters, which lie [symbolOffset] further on.
  final bool isSymbol;
  static const symbolOffset = 0xF000;

  /// How far letters reach above and below their foot, by what Windows goes by.
  final FontReach reach;

  /// That of Arial, which nearly all files ask for that ask for no other.
  static const FontReach usualReach = (ascent: 0.905, descent: 0.212);

  /// How far below the foot of the letters the square begins that each Japanese one fills.
  final double cellFoot;
  static const usualCellFoot = 0.12;
  final FontStroke? underline;
  final FontStroke? strikeThrough;

  /// In bytes.
  final int size;
  _Tables? _tables;

  /// Whether this is a name for this face alone. Those of its kind share the names in [families].
  bool isCalled(String name) => fullNames.contains(name) || postScriptName == name;

  /// Hands out a file with nothing but this face, once. Whoever draws with it keeps it, and a TV cannot hold it twice.
  Uint8List? takeBytes() {
    final tables = _tables;
    dropBytes();
    return tables == null || tables.isWhole ? tables?.bytes : tables.pack();
  }

  /// Whether [takeBytes] still has something to hand out.
  bool get hasBytes => _tables != null;

  /// For a face that nobody draws with, or that whoever does has already.
  void dropBytes() => _tables = null;
}

typedef FontReach = ({double ascent, double descent});

/// Reads what a font says about itself.
class _Describer {
  _Describer(this._tables) : _em = max(1, _tables.readUint16('head', 18) ?? 0);

  static const _familyName = 1;
  static const _fullName = 4;
  static const _postScriptName = 6;

  final _Tables _tables;

  /// The height of the letters in the units of the font.
  final int _em;

  FontFace describe() {
    final names = _tables.readNames();
    final families = {...?names[_familyName]};
    final postScriptName = names[_postScriptName]?.firstOrNull;
    final isBold = _hasStyle(inSelection: 0x20, inHead: 1);
    return FontFace._(
      id: '${postScriptName ?? families.firstOrNull} ${_tables.size} ${_tables.readUint32('head', 8)}',
      families: families,
      fullNames: {...?names[_fullName]},
      postScriptName: postScriptName,
      weight: _readWeight(isBold: isBold),
      isBold: isBold,
      isItalic: _hasStyle(inSelection: 0x201, inHead: 2),
      isPostScript: _tables.has('CFF ') || _tables.has('CFF2'),
      isSymbol: _readIsSymbol(),
      reach: _readReach(),
      cellFoot: -(_tables.readInt16('OS/2', 70) ?? 0) / _em,
      underline: _readStroke('post', position: 8, thickness: 10, isBelow: true),
      strikeThrough: _readStroke('OS/2', position: 28, thickness: 26, isBelow: false),
      size: _tables.size,
      tables: _tables,
    );
  }

  int _readWeight({required bool isBold}) => switch (_tables.readUint16('OS/2', 4) ?? 0) {
    0 => isBold ? 700 : 400,
    // Old fonts count from 1 to 9.
    4 => 350,
    5 => 400,
    final int old when old < 10 => old * 100,
    final int known => min(known, 1000),
  };

  bool _hasStyle({required int inSelection, required int inHead}) => switch (_tables.readUint16('OS/2', 62)) {
    final int selection => selection & inSelection != 0,
    null => (_tables.readUint16('head', 44) ?? 0) & inHead != 0,
  };

  FontReach _readReach() {
    final candidates = [
      (_tables.readInt16('OS/2', 74), _tables.readInt16('OS/2', 76)),
      (_tables.readInt16('hhea', 4), _negate(_tables.readInt16('hhea', 6))),
      (_tables.readInt16('OS/2', 68), _negate(_tables.readInt16('OS/2', 70))),
      (_tables.readInt16('head', 42), _negate(_tables.readInt16('head', 38))),
    ];
    for (final (above, below) in candidates) {
      if (above != null && below != null && above + below > 0) {
        return (ascent: above / _em, descent: below / _em);
      }
    }
    return FontFace.usualReach;
  }

  static int? _negate(int? value) => value == null ? null : -value;

  FontStroke? _readStroke(String table, {required int position, required int thickness, required bool isBelow}) {
    final (middle, width) = (_tables.readInt16(table, position), _tables.readInt16(table, thickness));
    if (middle == null || width == null || width <= 0 || (isBelow ? middle > 0 : middle < 0)) {
      return null;
    }

    return (top: (-middle - width / 2) / _em, thickness: width / _em);
  }

  bool _readIsSymbol() {
    final count = min(_tables.readUint16('cmap', 2) ?? 0, _mostRecords);
    final kinds = {
      for (var i = 0; i < count; i++) (_tables.readUint16('cmap', 4 + i * 8), _tables.readUint16('cmap', 6 + i * 8)),
    };
    const symbols = (3, 0);
    return kinds.contains(symbols) && !kinds.any((kind) => kind != symbols && (kind.$1 == 3 || kind.$1 == 0));
  }
}

const _mostRecords = 4000;
const _mostFaces = 64;
const _mostTables = 200;
const _collection = 0x74746366;

/// The kinds of files that hold a single font.
const _kinds = {0x00010000, 0x74727565, 0x4F54544F};

List<int> _findStarts(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 16 || data.getUint32(0) != _collection) {
    return const [0];
  }

  return [for (var i = 0; i < min(data.getUint32(8), _mostFaces); i++) data.getUint32(12 + i * 4)];
}

typedef _Table = ({int sum, int start, int length});

class _Tables {
  _Tables(this.bytes, this.start, this._tables);

  /// Null when something is missing that no font can do without.
  static _Tables? read(Uint8List bytes, int start) {
    final data = ByteData.sublistView(bytes);
    if (start + 12 > bytes.length || !_kinds.contains(data.getUint32(start))) {
      return null;
    }

    final tables = <String, _Table>{};
    final count = data.getUint16(start + 4);
    for (var i = 0; i < min(count, _mostTables); i++) {
      final at = start + 12 + i * 16;
      final table = (sum: data.getUint32(at + 4), start: data.getUint32(at + 8), length: data.getUint32(at + 12));
      if (table.start + table.length <= bytes.length) {
        tables[latin1.decode(Uint8List.sublistView(bytes, at, at + 4))] = table;
      }
    }
    final hasLetters = tables.containsKey('CFF ') || tables.containsKey('CFF2') || tables.containsKey('glyf');
    final isComplete = _needed.every(tables.containsKey) && hasLetters;
    return isComplete ? _Tables(bytes, start, tables) : null;
  }

  static const _needed = ['head', 'hhea', 'hmtx', 'maxp', 'cmap', 'name'];

  final Uint8List bytes;
  final int start;
  final Map<String, _Table> _tables;

  bool get isWhole => ByteData.sublistView(bytes).getUint32(0) != _collection;

  int get size => isWhole ? bytes.length : _tables.values.fold(0, (sum, table) => sum + table.length);

  bool has(String table) => _tables.containsKey(table);

  /// Null when the table is not there or not long enough.
  T? _read<T>(String table, int offset, int width, T Function(ByteData data, int at) read) {
    final found = _tables[table];
    return found == null || offset + width > found.length
        ? null
        : read(ByteData.sublistView(bytes), found.start + offset);
  }

  int? readUint16(String table, int offset) => _read(table, offset, 2, (data, at) => data.getUint16(at));

  int? readInt16(String table, int offset) => _read(table, offset, 2, (data, at) => data.getInt16(at));

  int? readUint32(String table, int offset) => _read(table, offset, 4, (data, at) => data.getUint32(at));

  /// By what they name. Those for Windows count, as they do for every other player.
  Map<int, List<String>> readNames() {
    final windows = <int, List<String>>{};
    final others = <int, List<String>>{};
    final strings = readUint16('name', 4) ?? 0;
    for (var i = 0; i < min(readUint16('name', 2) ?? 0, _mostRecords); i++) {
      final [platform, _, _, kind, length, offset] = [
        for (var field = 0; field < 6; field++) readUint16('name', 6 + i * 12 + field * 2) ?? 0,
      ];
      final text = _read('name', strings + offset, length, (_, at) => Uint8List.sublistView(bytes, at, at + length));
      if (text != null && length > 0) {
        final name = platform == 1 ? latin1.decode(text) : _decodeWide(text);
        ((platform == 3 ? windows : others)[kind] ??= []).add(name.trim().toLowerCase());
      }
    }
    return {...others, ...windows};
  }

  static String _decodeWide(Uint8List text) =>
      String.fromCharCodes([for (var i = 0; i + 1 < text.length; i += 2) text[i] << 8 | text[i + 1]]);

  /// Takes this font out of a file with several.
  Uint8List pack() {
    final entries = _tables.entries.toList();
    var at = 12 + entries.length * 16;
    final length = entries.fold(at, (sum, entry) => sum + _pad(entry.value.length));
    final file = Uint8List(length);
    final data = ByteData.sublistView(file)
      ..setUint32(0, ByteData.sublistView(bytes).getUint32(start))
      ..setUint16(4, entries.length);
    for (final (index, MapEntry(key: name, value: table)) in entries.indexed) {
      final entry = 12 + index * 16;
      file
        ..setAll(entry, latin1.encode(name))
        ..setRange(at, at + table.length, bytes, table.start);
      data
        ..setUint32(entry + 4, table.sum)
        ..setUint32(entry + 8, at)
        ..setUint32(entry + 12, table.length);
      at += _pad(table.length);
    }
    return file;
  }

  static int _pad(int length) => length + 3 & ~3;
}

/// The fonts that come with a video.
class FontBook {
  final _faces = <FontFace>[];
  final _found = <(String, int, bool), FontFace?>{};

  /// Passes over those that are there already.
  void add(Iterable<FontFace> faces) {
    for (final face in faces) {
      if (!_faces.any((known) => known.id == face.id)) {
        _faces.add(face);
        _found.clear();
      }
    }
  }

  /// The face that a file means, by the rules of libass. Null when none has this name.
  FontFace? find(String family, {required int weight, required bool isItalic}) =>
      _found.putIfAbsent((family, weight, isItalic), () {
        final name = normalizeFamily(family);
        FontFace? best;
        int? least;
        for (final face in _faces) {
          final distance = face.families.contains(name)
              ? _measureDistance(face, weight: weight, isItalic: isItalic)
              : (face.isCalled(name) ? 0 : null);
          if (distance != null && (least == null || distance < least)) {
            (best, least) = (face, distance);
          }
        }
        return best;
      });

  /// Upright letters can be made to lean and thin ones to look bold, which is better than the other way round.
  static int _measureDistance(FontFace face, {required int weight, required bool isItalic}) {
    final lean = isItalic == face.isItalic ? 0 : (isItalic ? 1 : 4);
    final thickened = face.weight + (isFaceThickened(face, weight: weight) ? 120 : 0);
    return lean + 73 * (thickened - weight).abs() ~/ 256;
  }
}

/// Whether letters are drawn bolder than they are in the font.
bool isFaceThickened(FontFace face, {required int weight}) => !face.isBold && weight > face.weight + 150;
