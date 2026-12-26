import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:core/src/downloads/mp4/mp4_boxes.dart';

import 'fake_folder.dart';

const _video = 1;
const _audio = 2;

/// A picture or a bit of sound: when it is decoded in milliseconds, how much later it is shown, whether it needs no other,
/// and what its bytes add up to.
typedef Sample = ({int time, int shift, bool isKey, int digest});

typedef _Run = ({int track, int start, List<int> fields, List<int> bytes});

/// A film in pieces of three seconds, with 25 pictures and 50 bits of sound in a second.
class FakeFilm {
  FakeFilm({
    this.pieceCount = 6,
    this.lacking = 0,
    this.tail = 0,
    this.isSong = false,
    this.codec = 'hvc1',
    this.soundCodec = 'mp4a',
    this.soundKind = 0x40,
    this.soundRate = 128000,
    this.lead = 0,
    this.lostShift,
    this.findSoundLag,
    this.findEarly,
    this.isRandom = false,
    this.laterLength = pieceLength,
    this.isUntimed = false,
    this.sides = (1920, 1080),
    int seed = 1,
  }) : _seed = seed;

  final int pieceCount;

  /// How much shorter than the others the last piece is.
  final int lacking;

  /// How much longer it is by the word of the server than there are pictures and sound. Its list then names one more piece,
  /// which there is not.
  final int tail;

  /// Whether it has no pictures. Then the server counts from 0 again whenever it begins anew.
  final bool isSong;
  final String codec;
  final String soundCodec;

  /// Which of the codecs it is that share the name `mp4a`, by its number there. This is AAC.
  final int soundKind;

  /// What the server guesses of its bitrate from the little it has read by then, which is written down in three places.
  final int soundRate;

  /// How much earlier than the picture the sound sets in.
  final int lead;

  /// What the server says of when the first picture of each piece is shown, when it has lost that.
  final int? lostShift;

  /// How much later than its pictures the sound of a piece ends, by the piece the server began at.
  final int Function(int from)? findSoundLag;

  /// Of a picture that is converted: how much earlier than it was asked for the server begins, by the piece. Its pictures
  /// are others wherever it begins, and so are the places where its pieces begin.
  final int Function(int from)? findEarly;

  /// Whether they are also others each time it begins at the same place.
  final bool isRandom;
  int _runs = 0;
  final int _seed;

  /// How long its pieces are once the server has begun anew, whatever it lists. It cuts at any key picture then.
  final int laterLength;

  /// Whether the server does not know how long it is. Then it only lists what it has made so far, always from the start.
  final bool isUntimed;

  /// How wide and how high it is.
  final (int, int) sides;

  static const pieceLength = 3000;
  static const _pictureLength = 40;
  static const _bitLength = 20;

  /// The first picture is shown so much later than it says, which the head takes back.
  static const _delay = _pictureLength;

  int get length => pieceCount * pieceLength - lacking;

  int get listedCount => ((length + tail) / pieceLength).ceil();

  /// The server never begins later than this before the end. What comes then has the number that it was asked for.
  static const _leastRest = 5000;

  int _beginOf(int from) {
    final latest = length + tail - _leastRest;
    final grid = isSong || findEarly != null ? _pictureLength : pieceLength;
    return from * pieceLength <= latest ? from * pieceLength : latest ~/ grid * grid;
  }

  int _startOf(int index, {required int from}) =>
      _beginOf(from) + (index - from) * (from == 0 ? pieceLength : laterLength);

  /// Whether there is anything at [index] when the server began at [from].
  bool hasPiece(int index, {required int from}) => _startOf(index, from: from) < length;

  int _lengthOf(int track) => track == _video ? _pictureLength : _bitLength;

  Uint8List _bytesOf(int track, int index, {int from = 0}) {
    final random = Random(_seed * 1000003 + track * 100003 + index + from * 10007);
    return Uint8List.fromList([
      for (var left = 6 + random.nextInt(track == _video ? 60 : 4); left > 0; left--) random.nextInt(256),
    ]);
  }

  bool _isKey(int track, int index) =>
      track == _audio || index % (laterLength < pieceLength ? 3 : pieceLength ~/ _pictureLength) == 0;

  /// Each third picture is shown after the two that come behind it, which are made from it.
  int _shiftOf(int track, int index) => track == _video && index % 3 == 0 ? 3 * _pictureLength : 0;

  /// The pictures of a converted film when the server began at [from].
  List<Sample> remadeFrom(int from) {
    final start = _beginOf(from) - (from == 0 ? 0 : findEarly!(from));
    return [
      for (var time = start; time < length; time += _pictureLength)
        (
          time: time,
          shift: _shiftOf(_video, (time - start) ~/ _pictureLength),
          isKey: _isKey(_video, (time - start) ~/ _pictureLength),
          digest: Object.hashAll(_bytesOf(_video, time ~/ _pictureLength, from: from)),
        ),
    ];
  }

  /// All of [track], as a player should find it in the file.
  List<Sample> samplesOf(int track) => [
    for (var time = 0, index = 0; time < length; time += _lengthOf(track), index++)
      (
        time: time,
        shift: _shiftOf(track, index),
        isKey: _isKey(track, index),
        digest: Object.hashAll(_bytesOf(track, index)),
      ),
  ];

  late final Uint8List head = Uint8List.fromList([
    ...writeBox('ftyp', (box) => box.addBytes(utf8.encode('iso5'))),
    ...writeBox('moov', (moov) {
      moov
        ..addBytes(_header('mvhd', [0, 0, 1000, 0, 7]))
        ..addBytes(isSong ? const [] : _track(_video, 'vide', codec, _delay))
        ..addBytes(_track(_audio, 'soun', soundCodec, 0))
        ..addBytes(
          writeBox('mvex', (box) {
            for (final track in [_video, _audio]) {
              box.addBytes(_header('trex', [track, 1, _lengthOf(track), 0, 0]));
            }
          }),
        );
    }),
  ]);

  static Uint8List _header(String type, List<int> values) => writeBox(type, (box) {
    box
      ..addVersion(0)
      ..addAll32(values);
  });

  Uint8List _track(int id, String kind, String codec, int delay) => writeBox('trak', (trak) {
    trak
      ..addBytes(_header('tkhd', [0, 0, id, 0, 0, 7]))
      ..addBytes(writeBox('edts', (box) => box.addBytes(_header('elst', [1, 0, delay, 0x10000]))))
      ..addBytes(
        writeBox('mdia', (mdia) {
          mdia
            ..addBytes(_header('mdhd', [0, 0, 1000, 0, 7]))
            ..addBytes(
              writeBox('hdlr', (box) {
                box
                  ..addVersion(0)
                  ..add32(0)
                  ..addBytes(utf8.encode(kind));
              }),
            )
            ..addBytes(
              writeBox('minf', (minf) {
                minf
                  ..addBytes(_header('dinf', [0]))
                  ..addBytes(
                    writeBox('stbl', (stbl) {
                      stbl
                        ..addBytes(
                          writeBox('stsd', (box) {
                            box
                              ..addVersion(0)
                              ..add32(1)
                              ..addBytes(writeBox(codec, id == _video ? _describePicture : _describeSound));
                          }),
                        )
                        ..addBytes(_header('stts', [0]));
                    }),
                  );
              }),
            );
        }),
      );
  });

  void _describePicture(BoxWriter box) => box.addBytes(
    Uint8List.sublistView(
      ByteData(78)
        ..setUint16(24, sides.$1)
        ..setUint16(26, sides.$2),
    ),
  );

  void _describeSound(BoxWriter box) {
    box.addBytes(Uint8List(28));
    if (soundCodec == 'mp4a') {
      final rates = BoxWriter()..addAll32([soundRate, soundRate]);
      final [kind, config] = [
        [soundKind, 0x15, 0, 0, 0, ...Uint8List.sublistView(rates.close('rate'), 8)],
        [0x11, 0x90],
      ];
      List<int> describe(int tag, List<int> content) => [tag, 0x80, 0x80, 0x80, content.length, ...content];
      box.addBytes(
        writeBox('esds', (box) {
          box
            ..addVersion(0)
            ..addBytes(
              describe(3, [
                0,
                2,
                0,
                ...describe(4, [...kind, ...describe(5, config)]),
                ...describe(6, [2]),
              ]),
            );
        }),
      );
    }
    box.addBytes(writeBox('btrt', (box) => box.addAll32([0, soundRate, soundRate])));
  }

  /// The piece at [index] when the server began at [from], and [sequence] is how many it made since.
  ///
  /// After it has begun anew the first pictures follow each other too fast, and the sound sets in late.
  Uint8List pieceAt(int index, {int from = 0}) {
    final isFirst = index == from;
    _runs += isFirst ? 1 : 0;
    final isLate = isFirst && index > 0;
    final start = _startOf(index, from: from);
    final end = min(length, _startOf(index + 1, from: from));
    final soundLag = findSoundLag?.call(from) ?? 0;
    final runs = [
      if (isSong)
        _runOf(_audio, start, end, countedFrom: _beginOf(from))
      else ...[
        if (from > 0 && findEarly != null)
          _remadeRun(start, from)
        else
          _runOf(_video, start, end, squashed: isLate ? 4 : 0),
        _runOf(
          _audio,
          start == 0 ? 0 : start + soundLag,
          end == length ? end : end + soundLag,
          lateBy: isLate ? 660 : 0,
        ),
      ],
    ];
    final data = runs.expand((run) => run.bytes).toList();
    Uint8List write(int dataStart) => writeBox('moof', (moof) {
      moof.addBytes(_header('mfhd', [index - from + 1]));
      var offset = dataStart;
      for (final run in runs) {
        moof.addBytes(
          writeBox('traf', (traf) {
            traf
              ..addBytes(_header('tfhd', [run.track]))
              ..addBytes(_header('tfdt', [run.start]))
              ..addBytes(
                writeBox('trun', (box) {
                  box
                    ..addVersion(0, 0xf01)
                    ..addAll32([run.fields.length ~/ 4, offset, ...run.fields]);
                }),
              );
          }),
        );
        offset += run.bytes.length;
      }
    });
    return Uint8List.fromList([
      ...writeBox('styp', (box) => box.addBytes(utf8.encode('msdh'))),
      ...write(write(0).length + 8),
      ...writeBox('mdat', (box) => box.addBytes(data)),
    ]);
  }

  _Run _remadeRun(int place, int from) {
    final start = place - findEarly!(from);
    final end = place + pieceLength >= length ? length : start + pieceLength;
    final samples = remadeFrom(from).where((sample) => sample.time >= start && sample.time < end);
    final fields = <int>[];
    final bytes = <int>[];
    for (final sample in samples) {
      final own = _bytesOf(_video, sample.time ~/ _pictureLength, from: isRandom ? 100 * _runs : from);
      fields.addAll([_pictureLength, own.length, sample.isKey ? 0 : _needsOthers, sample.shift]);
      bytes.addAll(own);
    }
    return (track: _video, start: start + lead, fields: fields, bytes: bytes);
  }

  static const _needsOthers = 0x10000;

  _Run _runOf(int track, int start, int end, {int lateBy = 0, int squashed = 0, int countedFrom = 0}) {
    final from = track == _audio ? start + lateBy : start;
    final fields = <int>[];
    final bytes = <int>[];
    for (var time = from; time < end; time += _lengthOf(track)) {
      final index = time ~/ _lengthOf(track);
      final sample = _bytesOf(track, index);
      final place = index - from ~/ _lengthOf(track);
      final length = track == _audio || place >= squashed ? _lengthOf(track) : 1;
      final lost = track == _video && place == 0 && start > 0 ? lostShift : null;
      fields.addAll([length, sample.length, _isKey(track, index) ? 0 : _needsOthers, lost ?? _shiftOf(track, index)]);
      bytes.addAll(sample);
    }
    final missing = track == _video ? lead + squashed * (_pictureLength - 1) : 0;
    return (track: track, start: from + missing - countedFrom, fields: fields, bytes: bytes);
  }
}

/// Makes pieces of a film when it is asked for them, as Jellyfin does: one after the other from where it was asked first,
/// and anew when it is asked for others or was told that nobody wants more. Under a name that is used again it still has
/// what it made the last time, which nobody should get.
class FakeConversions extends FakeSource {
  FakeConversions([FakeFilm? film]) : film = film ?? FakeFilm(), super({});

  /// All it has, whatever that is called.
  FakeFilm film;

  /// How far each has come since it began.
  final _runs = <String, ({int from, int next})>{};
  final _used = <String>{};

  /// Forgets what it was doing, as when it was started again.
  void forget() {
    _runs.clear();
    _used.clear();
  }

  /// Under which names it still makes pieces.
  Iterable<String> get running => _runs.keys;

  /// The numbers of the pieces it was asked for, in their order.
  final pieces = <int>[];

  /// Breaks off once so much of a piece was sent.
  ({int piece, int after})? breakAt;

  /// By the name of a film that is [FakeFilm.isUntimed]: how many of its pieces are listed so far.
  final _listed = <String, int>{};

  /// How many come with every look at the list.
  int listedAtOnce = 2;

  @override
  int? cutFor(String path) => switch (breakAt) {
    (:final piece, :final after) when path.endsWith('/$piece.mp4') => after,
    _ => super.cutFor(path),
  };

  @override
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start}) {
    final bytes = switch (uri.pathSegments) {
      ['videos' || 'audio', _, 'master.m3u8'] => utf8.encode(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n${film.isUntimed ? 'live' : 'main'}.m3u8?${uri.query}\n',
      ),
      ['videos' || 'audio', _, 'live.m3u8'] => utf8.encode(_listGrowing(uri.queryParameters['PlaySessionId']!)),
      ['videos' || 'audio', _, 'hls', final name, final piece] => _hand(int.parse(piece.split('.').first), name),
      ['videos' || 'audio', _, 'main.m3u8'] => utf8.encode(_list(uri.query)),
      ['videos' || 'audio', _, 'hls1', 'main', final piece] => _make(
        int.parse(piece.split('.').first),
        uri.queryParameters['PlaySessionId']!,
      ),
      _ => null,
    };
    if (bytes != null) {
      files[uri.path] = bytes;
    }
    return super.open(uri, authorization: authorization, start: start);
  }

  @override
  Future<void> tell(String method, Uri uri, {required String authorization}) {
    if (method == 'DELETE' && !isAway) {
      _runs.remove(uri.queryParameters['playSessionId']);
    }
    return super.tell(method, uri, authorization: authorization);
  }

  String _list(String query) => [
    '#EXTM3U',
    '#EXT-X-MAP:URI="hls1/main/-1.mp4?$query"',
    for (var i = 0; i < film.listedCount; i++) ...[
      '#EXTINF:${min(FakeFilm.pieceLength, film.length + film.tail - i * FakeFilm.pieceLength) / 1000}, nodesc',
      'hls1/main/$i.mp4?$query',
    ],
    '#EXT-X-ENDLIST',
  ].join('\n');

  String _listGrowing(String name) {
    if (!_runs.containsKey(name)) {
      _begin(name, 0);
    }
    final listed = _listed[name] = min(film.pieceCount, (_listed[name] ?? 0) + listedAtOnce);
    return [
      '#EXTM3U',
      '#EXT-X-PLAYLIST-TYPE:EVENT',
      '#EXT-X-MAP:URI="hls/$name/-1.mp4"',
      for (var i = 0; i < listed; i++) ...['#EXTINF:3.000000,', 'hls/$name/$i.mp4'],
      if (listed == film.pieceCount) '#EXT-X-ENDLIST',
    ].join('\n');
  }

  /// What is there already. Nothing is made because somebody asks for it.
  Uint8List? _hand(int number, String name) {
    if (!_runs.containsKey(name) || number >= _listed[name]!) {
      return null;
    }

    if (number >= 0) {
      pieces.add(number);
    }
    return number < 0 ? film.head : film.pieceAt(number);
  }

  Uint8List? _make(int number, String name) {
    if (number < 0) {
      if (!_runs.containsKey(name)) {
        _begin(name, 0);
      }
      return film.head;
    }

    pieces.add(number);
    final run = _runs[name];
    if (run == null || number < run.from || number > run.next) {
      _begin(name, number);
    } else if (!film.hasPiece(number, from: run.from)) {
      _runs[name] = (from: number, next: number);
    }
    final from = _runs[name]!.from;
    _runs[name] = (from: from, next: max(number + 1, _runs[name]!.next));
    return film.pieceAt(number, from: from);
  }

  void _begin(String name, int number) {
    if (!_used.add(name)) {
      throw StateError('What it made of $name before is still there');
    }

    _runs[name] = (from: number, next: number);
  }
}

/// What a player finds in a file, by its track.
Map<int, List<Sample>> readSamples(Uint8List file) {
  final moov = readBoxes(file).last;
  return {
    for (final trak in moov.findAll(['trak'])) (BoxReader(trak.find(['tkhd']))..skip(8)).next(): _read(file, trak),
  };
}

List<Sample> _read(Uint8List file, Mp4Box trak) {
  Mp4Box? find(String type) => trak.findAll(['mdia', 'minf', 'stbl', type]).firstOrNull;
  List<int> read(String type, {int skip = 0}) {
    final box = find(type);
    if (box == null) {
      return const [];
    }

    final reader = BoxReader(box)..skip(skip);
    return reader.nextAll(List.filled(reader.next(), 0));
  }

  // How often, and what.
  List<int> unpack(String type) {
    final box = find(type);
    if (box == null) {
      return const [];
    }

    final reader = BoxReader(box);
    return [
      for (var left = reader.next(); left > 0; left--)
        ...() {
          final count = reader.next();
          return List.filled(count, reader.nextSigned());
        }(),
    ];
  }

  final sizes = read('stsz', skip: 4);
  final durations = unpack('stts');
  final shifts = unpack('ctts');
  final keys = read('stss').toSet();
  final chunks = read('stco');
  final perChunk = BoxReader(find('stsc')!);
  final changes = [
    for (var left = perChunk.next(); left > 0; left--) (perChunk.next(), perChunk.next(), perChunk.next()),
  ];
  final samples = <Sample>[];
  var time = 0;
  for (final (number, chunk) in chunks.indexed) {
    final (_, count, _) = changes.lastWhere((change) => change.$1 <= number + 1);
    var at = chunk;
    for (var i = 0; i < count; i++) {
      final index = samples.length;
      samples.add((
        time: time,
        shift: shifts.elementAtOrNull(index) ?? 0,
        isKey: keys.isEmpty || keys.contains(index + 1),
        digest: Object.hashAll(Uint8List.sublistView(file, at, at + sizes[index])),
      ));
      at += sizes[index];
      time += durations[index];
    }
  }
  return samples;
}
