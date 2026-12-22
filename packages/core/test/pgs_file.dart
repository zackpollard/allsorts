import 'dart:typed_data';

import 'package:core/core.dart';

/// Colours of the discs these tests write: black, white and red.
const discBlack = (light: 16, red: 128, blue: 128, cover: 255);
const discWhite = (light: 235, red: 128, blue: 128, cover: 255);
const discRed = (light: 63, red: 240, blue: 102, cover: 255);

typedef DiscColor = ({int light, int red, int blue, int cover});
typedef DiscPlace = ({int number, int left, int top, (int, int, int, int)? cut});

DiscPlace newPlace(int number, {int left = 0, int top = 0, (int, int, int, int)? cut}) =>
    (number: number, left: left, top: top, cut: cut);

/// Writes subtitles made of pictures, one segment at a time.
class PgsFile {
  PgsFile({this.width = 1920, this.height = 1080});

  final int width;
  final int height;
  final _bytes = BytesBuilder();
  Duration _time = Duration.zero;

  int get length => _bytes.length;

  void segment(int type, List<int> content) => _bytes
    ..add([0x50, 0x47, ..._four(_time.inMicroseconds * 9 ~/ 100), 0, 0, 0, 0, type, ..._two(content.length)])
    ..add(content);

  /// Says what is on screen from [seconds] on. Only what [isEntry] starts all over.
  void compose(num seconds, List<DiscPlace> places, {bool isEntry = true, int palette = 0}) {
    _time = Duration(microseconds: (seconds * 1e6).round());
    segment(0x16, [
      ..._two(width),
      ..._two(height),
      ...[0x10, 0, 0, if (isEntry) 0x80 else 0, 0, palette, places.length],
      for (final (:number, :left, :top, :cut) in places) ...[
        ..._two(number),
        ...[0, cut == null ? 0 : 0x80],
        ..._two(left),
        ..._two(top),
        if (cut != null) ...[..._two(cut.$1), ..._two(cut.$2), ..._two(cut.$3), ..._two(cut.$4)],
      ],
    ]);
  }

  void colors(Map<int, DiscColor> colors, {int palette = 0}) => segment(0x14, [
    ...[palette, 0],
    for (final MapEntry(key: number, value: (:light, :red, :blue, :cover)) in colors.entries) ...[
      number,
      light,
      red,
      blue,
      cover,
    ],
  ]);

  /// [parts] is how many segments it is spread over.
  void picture(int number, {required int width, required int height, required List<int> packed, int parts = 1}) {
    final step = (packed.length / parts).ceil();
    for (var part = 0; part < parts; part++) {
      final isFirst = part == 0;
      segment(0x15, [
        ..._two(number),
        0,
        (isFirst ? 0x80 : 0) | (part == parts - 1 ? 0x40 : 0),
        if (isFirst) ...[..._four(packed.length + 4).skip(1), ..._two(width), ..._two(height)],
        ...packed.skip(part * step).take(step),
      ]);
    }
  }

  void end() => segment(0x80, const []);

  void add(List<int> bytes) => _bytes.add(bytes);

  /// A white block for a while, and nothing after that.
  void block(num seconds, {num shown = 2, int left = 100, int width = 40, int height = 10, bool isEntry = true}) {
    compose(seconds, [newPlace(0, left: left, top: 900)], isEntry: isEntry);
    if (isEntry) {
      colors({1: discWhite});
    }
    picture(
      0,
      width: width,
      height: height,
      packed: packRows([for (var row = 0; row < height; row++) List.filled(width, 1)]),
    );
    end();
    clear(seconds + shown);
  }

  void clear(num seconds) {
    compose(seconds, const [], isEntry: false);
    end();
  }

  /// Something players pass over, about [size] bytes of it.
  static List<int> newFiller(int size) => (PgsFile()..segment(0x17, List.filled(size, 0))).take();

  Uint8List take() => _bytes.toBytes();
}

/// Packs a picture whose points are numbers of colours the way discs do.
List<int> packRows(List<List<int>> rows) => [
  for (final row in rows) ...[
    for (var at = 0; at < row.length;)
      ...() {
        final color = row[at];
        final run = row.skip(at).takeWhile((other) => other == color).length;
        at += run;
        if (color != 0 && run < 3) {
          return List.filled(run, color);
        }

        final size = run < 64 ? [run] : [run >> 8 | 0x40, run & 0xff];
        return color == 0 ? [0, ...size] : [0, size.first | 0x80, ...size.skip(1), color];
      }(),
    ...[0, 0],
  ],
];

/// The colours of a picture row by row, as `black`, `white`, `red`, or the numbers they are made of. `.` is nothing.
List<String> show(PgsPicture picture) {
  final points = picture.unpack();
  return [
    for (var y = 0; y < picture.height; y++)
      [
        for (var x = 0; x < picture.width; x++) _name(points.sublist((y * picture.width + x) * 4).take(4).toList()),
      ].join(' '),
  ];
}

String _name(List<int> point) => switch (point) {
  [0, 0, 0, 0] => '.',
  [0, 0, 0, 255] => 'black',
  [255, 255, 255, 255] => 'white',
  [255, 1, 0, 255] => 'red',
  _ => '$point',
};

List<int> _two(int number) => [number >> 8 & 0xff, number & 0xff];

List<int> _four(int number) => [..._two(number >> 16), ..._two(number)];
