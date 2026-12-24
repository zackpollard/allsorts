import 'dart:typed_data';

import 'package:core/src/downloads/mp4/mp4_boxes.dart';
import 'package:core/src/downloads/mp4/piece_joiner.dart';
import 'package:core/src/downloads/piece_file.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fake_pieces.dart';

void main() {
  late MemoryFolder folder;
  late FakeFilm film;

  setUp(() {
    folder = MemoryFolder();
    film = FakeFilm();
  });

  Future<PieceUse> put(
    PieceFile sut,
    Uint8List piece, {
    Duration startsAt = Duration.zero,
    bool isSought = false,
    int chunk = 1000,
  }) async {
    final reader = sut.read(startsAt: startsAt, isSought: isSought);
    final chunks = [
      for (var at = 0; at < piece.length; at += chunk) piece.sublist(at, (at + chunk).clamp(0, piece.length)),
    ];
    await for (final bytes in reader.read(Stream.fromIterable(chunks))) {
      await folder.append('film', bytes);
    }
    return reader.use!;
  }

  Future<PieceFile> make(int count) async {
    final sut = await PieceFile.begin(folder, 'film', film.head);
    for (var i = 0; i < count; i++) {
      expect(await put(sut, film.pieceAt(i)), PieceUse.next);
    }
    return sut;
  }

  /// That what is in the folder is the film, whatever happened to it on the way.
  void expectFilm() {
    final tracks = readSamples(folder.files['film']!);
    expect(tracks, {1: film.samplesOf(1), 2: film.samplesOf(2)});
  }

  group('a file from pieces', () {
    test('has all pictures and all sound at their times', () async {
      final sut = await make(6);
      expect(sut.endsAt, const Duration(seconds: 18));
      await sut.finish();
      expectFilm();
      expect(sut.size, folder.files['film']!.length);
    });

    test('shows each picture where it belongs, also when the server has lost when that is', () async {
      final right = film;
      for (final shift in [0, 40, 80]) {
        film = FakeFilm(lostShift: shift);
        await (await make(6)).finish();
        film = right;
        expectFilm();
      }
    });

    test('says how long it is, and leaves out what is not shown at first', () async {
      await (await make(6)).finish();
      final moov = readBoxes(folder.files['film']!).last;
      List<int> read(Mp4Box box, int count) => BoxReader(box).nextAll(List.filled(count, 0));
      expect(read(moov.find(['mvhd']), 5), [0, 0, 1000, 18000, 7]);
      final [video, audio] = [
        ...moov.findAll(['trak']),
      ];
      expect(read(video.find(['tkhd']), 6), [0, 0, 1, 0, 18000, 7]);
      expect(read(video.find(['edts', 'elst']), 4), [1, 18000, 40, 0x10000]);
      expect(read(video.find(['mdia', 'mdhd']), 5), [0, 0, 1000, 18040, 7]);
      expect(read(audio.find(['tkhd']), 6), [0, 0, 2, 0, 18000, 7]);
      expect(read(audio.find(['edts', 'elst']), 4), [1, 18000, 0, 0x10000]);
      expect(moov.findAll(['mvex']), isEmpty);
    });

    // Some players begin with the first picture at once unless they are told to wait.
    test('waits with the picture for as long as there is only sound', () async {
      film = FakeFilm(lead: 42);
      await (await make(6)).finish();
      expectFilm();
      final video = readBoxes(folder.files['film']!).last.findAll(['trak']).first;
      final edits = BoxReader(video.find(['edts', 'elst']));
      expect(edits.nextAll(List.filled(7, 0)), [2, 42, 0xffffffff, 0x10000, 18000, 40, 0x10000]);
      expect(BoxReader(video.find(['tkhd'])).nextAll(List.filled(5, 0)).last, 18042);
    });

    test('keeps what the server said of the pictures', () async {
      await (await make(1)).finish();
      final description = readBoxes(folder.files['film']!).last.find(['trak', 'mdia', 'minf', 'stbl', 'stsd']);
      expect(String.fromCharCodes(description.content), contains('hvc1'));
    });

    // Players of Apple leave out the first 44 milliseconds of such sound when nothing is said of it.
    for (final (codec, isSaid) in [('mp4a', true), ('ec-3', false)]) {
      test('${isSaid ? 'says' : 'does not say'} that sound in $codec needs the bit before it', () async {
        film = FakeFilm(soundCodec: codec);
        await (await make(6)).finish();
        final [video, audio] = [
          ...readBoxes(folder.files['film']!).last.findAll(['trak']),
        ];
        List<List<int>> read(Mp4Box track, String type) => [
          for (final box in track.findAll(['mdia', 'minf', 'stbl', type])) box.content,
        ];
        expect(read(video, 'sgpd'), isEmpty);
        expect(read(video, 'sbgp'), isEmpty);
        expect(read(audio, 'sgpd'), [
          if (isSaid) [1, 0, 0, 0, ...'roll'.codeUnits, 0, 0, 0, 2, 0, 0, 0, 1, 0xff, 0xff],
        ]);
        expect(read(audio, 'sbgp'), [
          if (isSaid) [0, 0, 0, 0, ...'roll'.codeUnits, 0, 0, 0, 1, 0, 0, 900 >> 8, 900 & 0xff, 0, 0, 0, 1],
        ]);
      });
    }

    test('is the same whatever comes at a time', () async {
      await (await make(2)).finish();
      final whole = folder.files.remove('film');
      for (final chunk in [1, 7, 8, 9, 5000]) {
        final sut = await PieceFile.begin(folder, 'film', film.head);
        await put(sut, film.pieceAt(0), chunk: chunk);
        await put(sut, film.pieceAt(1), chunk: chunk);
        await sut.finish();
        expect(folder.files['film'], whole, reason: '$chunk at a time');
      }
    });

    test('is only finished once', () async {
      final sut = await make(1);
      await sut.finish();
      final whole = folder.files['film'];
      await sut.finish();
      final again = (await PieceFile.recall(folder, 'film'))!;
      expect(again.isOver, isTrue);
      await again.finish();
      expect(folder.files['film'], whole);
    });
  });

  group('after a break', () {
    /// The server has begun anew at [from].
    Future<void> goOn(PieceFile sut, {required int from}) async {
      var isSought = true;
      for (var i = from; i < film.pieceCount; i++) {
        final startsAt = Duration(milliseconds: i * FakeFilm.pieceLength);
        final use = await put(
          sut,
          film.pieceAt(i, from: from),
          startsAt: startsAt,
          isSought: isSought,
        );
        expect(use, isNot(PieceUse.apart), reason: 'piece $i');
        isSought = isSought && use == PieceUse.known;
      }
      await sut.finish();
    }

    test('it goes on in the piece before', () async {
      await goOn(await make(3), from: 2);
      expectFilm();
    });

    test('it goes on from far before', () async {
      await goOn(await make(4), from: 1);
      expectFilm();
    });

    test('no sound is lost when the server divides it in another place', () async {
      film = FakeFilm(findSoundLag: (from) => from == 0 ? 0 : 20);
      await goOn(await make(3), from: 2);
      expectFilm();
    });

    test('sound alone goes on by the list of the server, down to its last bit', () async {
      film = FakeFilm(isSong: true, lacking: 2900);
      for (final from in [0, 1, 2]) {
        await goOn(await make(3), from: from);
        expect(readSamples(folder.files['film']!), {2: film.samplesOf(2)}, reason: 'from piece $from');
      }
    });

    group('a picture that is converted anew', () {
      /// That it goes over from one conversion to another between two groups of pictures, at [seam] milliseconds.
      void expectSeam(int seam, {required int from}) {
        final tracks = readSamples(folder.files['film']!);
        final before = film.remadeFrom(0).where((sample) => sample.time < seam);
        final after = film.remadeFrom(from).where((sample) => sample.time >= seam);
        expect(after.first.isKey, isTrue);
        expect(tracks, {
          1: [...before, ...after],
          2: film.samplesOf(2),
        });
      }

      test('takes the place of what there was from its first group on', () async {
        film = FakeFilm(findEarly: (from) => 240);
        await goOn(await make(3), from: 2);
        expectSeam(2 * 3000 - 240, from: 2);
      });

      test('does so in the next group when it would take away what others are made from', () async {
        // Its first group begins in the middle of three pictures that belong together, and is the only one that does.
        film = FakeFilm(findEarly: (from) => 280);
        final sut = await make(3);
        expect(await put(sut, film.pieceAt(2, from: 2), isSought: true), PieceUse.known);
        expect(await put(sut, film.pieceAt(3, from: 2), isSought: true), PieceUse.apart);
        await goOn(sut, from: 0);
        expectSeam(3 * 3000, from: 0);
      });

      test('is the same one after the app was ended', () async {
        film = FakeFilm(findEarly: (from) => 240);
        final sut = await make(3);
        expect(await put(sut, film.pieceAt(2, from: 2), isSought: true), PieceUse.next);
        final again = (await PieceFile.recall(folder, 'film'))!;
        expect(again.endsAt, sut.endsAt);
        await goOn(again, from: 1);
        expectSeam(1 * 3000 - 240, from: 1);
      });
    });

    test('it goes on wherever the app was ended', () async {
      await make(3);
      final whole = folder.files['film']!;
      final second = (await make(2)).size;
      // Each byte around the borders of what is written, and some between.
      final cuts = [
        for (var at = second; at < whole.length; at++)
          if (at < second + 40 || at % 97 == 0 || at > whole.length - 3) at,
      ];
      for (final cut in cuts) {
        folder.files['film'] = whole.sublist(0, cut);
        final sut = (await PieceFile.recall(folder, 'film'))!;
        expect(sut.endsAt, const Duration(seconds: 6), reason: 'at $cut');
        expect(folder.files['film'], hasLength(second));
        await goOn(sut, from: 1);
        expectFilm();
      }
    });

    test('it goes on when the list of all samples was cut off', () async {
      final sut = await make(6);
      final size = sut.size;
      await sut.finish();
      for (final cut in [size + 1, size + 8, size + 500, folder.files['film']!.length - 1]) {
        folder.files['film'] = folder.files['film']!.sublist(0, cut);
        final again = (await PieceFile.recall(folder, 'film'))!;
        expect(folder.files['film'], hasLength(size));
        await again.finish();
        expectFilm();
      }
    });

    test('nothing goes on without a piece that is there already', () async {
      final sut = await make(3);
      expect(await put(sut, film.pieceAt(3, from: 3), isSought: true), PieceUse.apart);
      expect(await put(sut, film.pieceAt(3, from: 3)), PieceUse.apart);
      expect(sut.endsAt, const Duration(seconds: 9));
    });

    test('a server that began anew meanwhile is noticed', () async {
      final sut = await make(3);
      final size = sut.size;
      expect(await put(sut, film.pieceAt(3, from: 2)), PieceUse.apart);
      expect(sut.size, size);
    });

    test('pictures that were converted anew are found by their times', () async {
      final sut = await make(3);
      final other = FakeFilm(seed: 2);
      expect(await put(sut, other.pieceAt(2, from: 0)), PieceUse.apart);
      expect(await put(sut, other.pieceAt(2, from: 1), isSought: true), PieceUse.next);
      expect(sut.endsAt, const Duration(seconds: 9));
      expect(await put(sut, other.pieceAt(3, from: 1), isSought: true), PieceUse.next);
      expect(sut.endsAt, const Duration(seconds: 12));
    });

    test('is over when the server twice has no more', () async {
      final sut = await make(6);
      expect(sut.isOver, isFalse);
      expect(await put(sut, film.pieceAt(5, from: 4), isSought: true), PieceUse.known);
      expect(sut.isOver, isFalse);
      expect(await put(sut, film.pieceAt(5, from: 4), isSought: true), PieceUse.known);
      expect(sut.isOver, isTrue);
    });
  });

  group('what cannot be used', () {
    for (final (what, head) in [
      ('nothing', <int>[]),
      ('words', 'Error processing request.'.codeUnits),
      ('a head without tracks', writeBox('ftyp', (box) {})),
    ]) {
      test('as a head: $what', () async {
        await expectLater(PieceFile.begin(folder, 'film', Uint8List.fromList(head)), throwsFormatException);
        expect(folder.files, isEmpty);
      });
    }

    test('are words instead of a piece', () async {
      final sut = await make(1);
      await expectLater(
        put(sut, Uint8List.fromList('Error processing request.'.codeUnits)),
        throwsA(anyOf(isFormatException, isA<ServerUnreachable>())),
      );
      expect(sut.endsAt, const Duration(seconds: 3));
    });

    test('are samples about which nothing was said', () async {
      final sut = await make(1);
      await expectLater(put(sut, writeBox('mdat', (box) => box.add32(1))), throwsFormatException);
    });

    test('is a piece with a track that nobody knows', () async {
      final sut = await PieceFile.begin(folder, 'film', film.head);
      final piece = film.pieceAt(0);
      final at = String.fromCharCodes(piece).indexOf('tfhd');
      piece[at + 11] = 9;
      await expectLater(put(sut, piece), throwsFormatException);
    });

    test('is a piece that was cut off', () async {
      final piece = film.pieceAt(1);
      for (final cut in [0, 5, 20, 700, piece.length - 1]) {
        final sut = await make(1);
        await expectLater(put(sut, piece.sublist(0, cut)), throwsA(isA<ServerUnreachable>()), reason: '$cut');
      }
    });

    test('is what is no such file', () async {
      expect(await PieceFile.recall(folder, 'film'), isNull);
      for (final bytes in [Uint8List(0), Uint8List(4), bytesOf(300), film.head.sublist(0, 20)]) {
        folder.files['film'] = bytes;
        expect(await PieceFile.recall(folder, 'film'), isNull);
      }
    });
  });

  test('the name of the conversion is in the file, also after the app was ended', () async {
    final sut = await PieceFile.begin(folder, 'film', film.head);
    expect(sut.conversion, isNull);
    await sut.noteConversion('phone-1');
    await put(sut, film.pieceAt(0));
    await sut.noteConversion('phone-2');
    expect((await PieceFile.recall(folder, 'film'))!.conversion, 'phone-2');
    expect(folder.files['film'], hasLength(sut.size));
  });

  test('pieces belong to it while the server describes them the same way', () async {
    final sut = await make(1);
    expect(sut.isOf(film.head), isTrue);
    // It guesses anew each time how much sound takes.
    expect(sut.isOf(FakeFilm(soundRate: 131500).head), isTrue);
    expect(sut.isOf(FakeFilm(codec: 'avc1').head), isFalse);
    expect(sut.isOf(FakeFilm(soundCodec: 'ac-3').head), isFalse);
    expect(sut.isOf(FakeFilm(soundKind: 0xa9).head), isFalse);
    expect(sut.isOf(FakeFilm(isSong: true).head), isFalse);
    expect(sut.isOf(Uint8List(0)), isFalse);
  });
}
