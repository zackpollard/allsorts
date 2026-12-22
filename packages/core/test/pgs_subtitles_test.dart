import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'pgs_file.dart';

/// Asks until everything around [moment] is there. Returns what is on screen then, by its distance from the left.
Future<int?> watch(PgsSubtitles sut, Duration moment) async {
  while (await sut.follow(moment)) {}
  return sut.at(moment)?.pictures.firstOrNull?.left;
}

Future<PgsSubtitles> openFile(Uint8List bytes, {FakeFiles? files, DateTime Function()? now}) => PgsSubtitles.load(
  FakeServer(const {}).client(),
  files ?? FakeFiles({'/Videos/i1/s1/Subtitles/2/Stream.pgssub': bytes}),
  itemId: 'i1',
  sourceId: 's1',
  index: 2,
  now: now,
);

void main() {
  /// Every ten seconds a picture for five, [count] of them. Each is as far from the left as its number.
  Uint8List newFilm(int count, {int entryEvery = 1}) {
    final random = Random(1);
    final file = PgsFile();
    for (var i = 0; i < count; i++) {
      file
        ..compose(i * 10, [newPlace(0, left: i)], isEntry: i % entryEvery == 0)
        ..colors({1: discWhite})
        ..picture(0, width: 200, height: 40, packed: [for (var n = 0; n < 9000; n++) 1 + random.nextInt(255)])
        ..end()
        ..clear(i * 10 + 5);
    }
    return file.take();
  }

  Duration at(num seconds) => Duration(milliseconds: (seconds * 1000).round());

  test('shows what is on at a moment, and says when that changes', () async {
    final sut = await openFile(newFilm(5));
    await watch(sut, Duration.zero);

    expect(sut.at(at(12))!.pictures.single.left, 1);
    expect(sut.changeAfter(at(12)), at(15));
    expect(sut.at(at(15))!.pictures, isEmpty);
    expect(sut.changeAfter(at(15)), at(20));
    expect(sut.changeAfter(at(45)), isNull);
  });

  test('shows nothing before it knows', () async {
    final sut = await openFile(newFilm(400));

    expect(sut.at(at(3)), isNull);
    expect(await sut.follow(at(3)), isTrue);
    expect(sut.at(at(3))!.pictures, hasLength(1));
    expect(sut.at(at(3900)), isNull);
  });

  for (final (name, entryEvery) in [('each picture starts all over', 1), ('few pictures start all over', 37)]) {
    test('finds every place in a large file where $name', () async {
      final film = newFilm(600, entryEvery: entryEvery);
      final sut = await openFile(film);
      final random = Random(5);

      for (var i = 0; i < 60; i++) {
        final number = random.nextInt(600);

        expect(await watch(sut, at(number * 10 + 2)), number);
        expect(await watch(sut, at(number * 10 + 7)), isNull);
      }
    });
  }

  test('reads only a little of a large file to get to a place', () async {
    final film = newFilm(1900);
    final files = FakeFiles({'Stream.pgssub': film});
    final sut = await openFile(film, files: files);

    expect(await watch(sut, at(15002)), 1500);

    final read = [for (final (start, end) in files.reads) end - start].fold(0, (sum, size) => sum + size);
    expect(read, lessThan(film.length ~/ 10));
  });

  test('reads on as the film goes on, and not before', () async {
    final film = newFilm(1900);
    final files = FakeFiles({'Stream.pgssub': film});
    final sut = await openFile(film, files: files);
    await watch(sut, Duration.zero);
    final first = files.reads.length;

    expect(await sut.follow(at(1)), isFalse);
    for (var second = 0; second < 600; second++) {
      await watch(sut, at(second));
      expect(sut.at(at(second)), isNotNull);
    }

    expect(files.reads.length - first, lessThan(8));
  });

  test('has a short jump back at hand', () async {
    final film = newFilm(1900);
    final files = FakeFiles({'Stream.pgssub': film});
    final sut = await openFile(film, files: files);
    for (var second = 0; second < 600; second += 5) {
      await watch(sut, at(second));
    }
    final before = files.reads.length;

    expect(sut.at(at(572))!.pictures.single.left, 57);
    expect(await sut.follow(at(572)), isFalse);
    expect(files.reads, hasLength(before));
  });

  test('takes a moment before the film for its beginning', () async {
    final sut = await openFile(newFilm(3));

    expect(await watch(sut, at(-4)), isNull);
    expect(sut.changeAfter(at(-4)), Duration.zero);
  });

  test('asks once when a server only has the whole file', () async {
    final film = newFilm(600);
    final files = FakeFiles({'Stream.pgssub': film}, isWhole: true);
    final sut = await openFile(film, files: files);

    expect(await watch(sut, at(5002)), 500);
    expect(files.reads, hasLength(1));
  });

  test('lets the rest of the app have its turn, also when the whole file is here', () async {
    final film = newFilm(400);
    final sut = await openFile(film, files: FakeFiles({'/Stream.pgssub': film}, isWhole: true));
    var turns = 0;
    final timer = Timer.periodic(Duration.zero, (_) => turns++);

    await watch(sut, at(3500));
    timer.cancel();

    expect(turns, isPositive);
  });

  test('does not read twice at once', () async {
    final sut = await openFile(newFilm(3));

    expect(await Future.wait([sut.follow(Duration.zero), sut.follow(at(1))]), [true, false]);
  });

  group('while the server is away', () {
    var now = DateTime(2026);

    Future<(PgsSubtitles, FakeFiles)> newAway() async {
      final film = newFilm(600);
      final files = FakeFiles({'Stream.pgssub': film});
      final sut = await openFile(film, files: files, now: () => now);
      files.failure = const ServerUnreachable('');
      return (sut, files);
    }

    test('waits a little, and goes on', () async {
      final (sut, files) = await newAway();
      expect(await watch(sut, at(5002)), isNull);
      files.failure = null;

      expect(await sut.follow(at(5002)), isFalse);
      now = now.add(retryDelay);

      expect(await watch(sut, at(5002)), 500);
    });

    test('gives up in the end', () async {
      final (sut, _) = await newAway();
      for (var i = 1; i < pgsTries; i++) {
        expect(await sut.follow(at(5002)), isFalse);
        now = now.add(retryDelay);
      }

      await expectLater(sut.follow(at(5002)), throwsA(isA<ServerUnreachable>()));
    });
  });

  for (final (name, bytes) in [
    ('something else', 'WEBVTT\n\nIt is not made of pictures'.codeUnits),
    ('nothing', <int>[]),
  ]) {
    test('refuses a file with $name', () async {
      await expectLater(openFile(Uint8List.fromList(bytes)), throwsA(isA<DamagedFile>()));
    });
  }

  test('loses only the picture whose time is wrong, wherever it is in the file', () async {
    final film = newFilm(40);
    final places = [
      for (var i = 0; i + PgsReader.headerSize <= film.length; i++)
        if (PgsReader.isSegment(film, i) && film[i + 10] == 0x16) i,
    ];
    expect(places, hasLength(80), reason: 'one for each picture and one for its end');
    for (final (number, place) in places.indexed) {
      final broken = Uint8List.fromList(film);
      ByteData.sublistView(broken).setUint32(place + 2, 40000 * 90000);
      final sut = await openFile(broken);

      final shown = [for (var i = 0; i < 40; i++) await watch(sut, at(i * 10 + 2))];

      expect(shown, [for (var i = 0; i < 40; i++) number == i * 2 ? null : i]);
    }
  });

  test('gets through any broken file', () async {
    final film = newFilm(60);
    final random = Random(2);
    for (var round = 0; round < 30; round++) {
      final broken = Uint8List.fromList(film.sublist(0, 20 + random.nextInt(film.length - 20)));
      for (var i = 0; i < 1 << (round ~/ 2); i++) {
        broken[13 + random.nextInt(broken.length - 13)] = random.nextInt(256);
      }
      final sut = await openFile(broken);

      for (var i = 0; i < 10; i++) {
        await watch(sut, at(random.nextInt(600)));
      }
    }
  });
}
