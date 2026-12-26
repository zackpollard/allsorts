import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/disk_folder.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/fake_folder.dart';
import 'harness.dart';

void main() {
  late Directory disk;
  late List<TitlePlace> places;
  late String chosen;
  late DiskFolder sut;

  TitlePlace placeAt(String name, {bool isCard = false}) =>
      TitlePlace(id: isCard ? name : '', path: '${disk.path}/$name/titles', free: 1, total: 2, isCard: isCard);

  DiskFolder newFolder() => DiskFolder(
    findPlaces: () async => places,
    findChosen: () => chosen,
    measure: (place) async => place.isCard ? 11 : 22,
  );

  setUp(() async {
    disk = await Directory.systemTemp.createTemp('titles');
    places = [placeAt('own')];
    chosen = '';
    sut = newFolder();
    await sut.list();
  });
  tearDown(() => disk.delete(recursive: true));

  Uint8List bytes(String text) => Uint8List.fromList(text.codeUnits);

  Future<void> putCardIn() async {
    await Directory('${disk.path}/card').create();
    places = [placeAt('own'), placeAt('card', isCard: true)];
    await sut.list();
  }

  bool isAt(String path) => File('${disk.path}/$path').existsSync();

  test('keeps what comes bit by bit, and gives it its name once it is whole', () async {
    await sut.append('film.part', bytes('abc'));
    await sut.append('film.part', bytes('def'));
    expect(await sut.getSize('film'), isNull);
    expect(await sut.getSize('film.part'), 6);

    await sut.cut('film.part', 5);
    await sut.rename('film.part', 'film');
    expect(await sut.list(), {'film': 5});
    expect(await sut.read('film', 1, 3), bytes('bc'));
    expect(await sut.read('film', 3, 100), bytes('de'));
    expect(File.fromUri(sut.locate('film')).readAsStringSync(), 'abcde');
    expect(sut.locate('film').isAbsolute, isTrue);

    await sut.delete('film');
    await sut.delete('film');
    expect(await sut.list(), isEmpty);
  });

  test('writes over a small file, and leaves nothing beside it', () async {
    await sut.write('wish', bytes('old'));
    await sut.write('wish', bytes('new one'));
    expect(await sut.list(), {'wish': 7});
  });

  group('with a card', () {
    setUp(() async {
      await sut.append('before', bytes('own'));
      await putCardIn();
      chosen = 'card';
    });

    test('has new files go there, and what is to be remembered stay in the device', () async {
      await sut.append('film.part', bytes('abc'));
      await sut.append('before', bytes('ed'));
      await sut.write('wish', bytes('{}'));
      await sut.rename('film.part', 'film');
      expect(await sut.list(), {'film': 3, 'before': 5, 'wish': 2});
      expect((isAt('card/titles/film'), isAt('own/titles/wish'), isAt('own/titles/before')), (true, true, true));
      expect(await sut.getRoom(), 11);

      chosen = '';
      expect(await sut.getRoom(), 22);
      expect(await sut.read('film', 0, 3), bytes('abc'));
      await sut.delete('film');
      expect(isAt('card/titles/film'), isFalse);
    });

    test('says how much room there is where a file is', () async {
      expect((await sut.getRoom(of: 'before'), await sut.getRoom(of: 'new')), (22, 11));
    });

    test('takes a file along that was begun in the device', () async {
      expect(await sut.move('before'), isTrue);
      expect((isAt('own/titles/before'), isAt('card/titles/before')), (false, true));
      await sut.append('before', bytes('ed'));
      expect(await sut.read('before', 0, 9), bytes('owned'));

      expect(await sut.move('before'), isFalse);
      expect(await sut.move('nothing'), isFalse);
      expect(await sut.list(), {'before': 5});

      chosen = '';
      expect(await sut.move('before'), isTrue);
      expect(await sut.list(), {'before': 5});
      expect(isAt('card/titles/before'), isFalse);
    });

    test('leaves a file where it is that the card does not take', () async {
      await Directory('${disk.path}/card/titles').create();
      final isFull = await Process.run('ln', ['-s', '/dev/full', '${disk.path}/card/titles/before.new']);
      expect(isFull.exitCode, 0);
      await expectLater(sut.move('before'), throwsA(isA<NoRoomLeft>()));
      expect(await sut.list(), {'before': 3});
    }, skip: !File('/dev/full').existsSync());

    test('that somebody chooses in the middle of a film takes all of it, and the device keeps its room', () async {
      const film = 3000000;
      final folder = DiskFolder(
        findPlaces: () async => places,
        findChosen: () => chosen,
        measure: (place) async => place.isCard ? 9 * roomToKeep : roomToKeep + film ~/ 3,
      );
      final order = FetchOrder(
        name: 'film',
        uri: Uri.parse('http://server/film'),
        authorization: '',
        lane: FetchLane.videos,
        size: film,
      );
      await folder.list();
      chosen = '';
      await folder.append(PlainFetcher.partOf(order), bytesOf(film ~/ 3));
      final fetcher = PlainFetcher(
        folder: folder,
        source: FakeSource({'/film': bytesOf(film)})..chunk = 65536,
        logger: MemoryLogger(),
        now: DateTime.now,
      );
      Future<FetchReport> findEnd() => fetcher.reports.firstWhere((report) => report.phase != FetchPhase.running);

      final stopped = findEnd();
      await fetcher.want([order]);
      expect((await stopped).problem, FetchProblem.noRoom);

      chosen = 'card';
      final done = findEnd();
      await fetcher.retry();
      expect((await done).phase, FetchPhase.done);
      expect((isAt('own/titles/${PlainFetcher.partOf(order)}'), isAt('card/titles/film')), (false, true));
      expect(await folder.read('film', 0, film), bytesOf(film));
    });

    test('that goes takes only what is on it', () async {
      await sut.append('film', bytes('abc'));
      await Directory('${disk.path}/card').rename('${disk.path}/pocket');
      places = [placeAt('own')];
      expect(await sut.list(), {'before': 3});
      await expectLater(sut.getRoom(), throwsA(isA<PlaceGone>()));
      await expectLater(sut.append('other', bytes('x')), throwsA(isA<PlaceGone>()));

      await Directory('${disk.path}/pocket').rename('${disk.path}/card');
      await putCardIn();
      expect(await sut.list(), {'before': 3, 'film': 3});
    });

    group('that is not there', () {
      setUp(() async {
        await sut.append('film.part', bytes('abc'));
        await sut.rename('film.part', 'film');
        await sut.append('half.part', bytes('x'));
        await Directory('${disk.path}/card').rename('${disk.path}/pocket');
        places = [placeAt('own')];
        chosen = '';
      });

      Future<void> putBack() async {
        await Directory('${disk.path}/pocket').rename('${disk.path}/card');
        await putCardIn();
      }

      for (final (name, isAnew) in [('', false), (', also after a restart', true)]) {
        test('is known to have what is whole on it$name', () async {
          final folder = isAnew ? newFolder() : sut;
          expect(await folder.list(), {'before': 3});
          expect(folder.away, {'film'});

          await putBack();
          expect(await folder.list(), {'before': 3, 'film': 3, 'half.part': 1});
          expect(folder.away, isEmpty);
        });
      }

      test('is not waited for with what somebody has thrown away', () async {
        await sut.list();
        await sut.delete('film');
        await sut.list();
        expect(sut.away, isEmpty);
        final later = newFolder();
        await later.list();
        expect(later.away, isEmpty);
      });

      test('has nothing twice once it is back', () async {
        await sut.append('film', bytes('new'));
        await putBack();
        expect(await sut.list(), {'before': 3, 'film': 3, 'half.part': 1});
        expect(await sut.read('film', 0, 3), bytes('new'));
        expect((isAt('own/titles/film'), isAt('card/titles/film')), (true, false));
      });
    });

    test('that goes at the very end of a file leaves no empty one in its place', () async {
      await sut.append('film.part', bytes('abc'));
      await Directory('${disk.path}/card').rename('${disk.path}/pocket');
      await expectLater(sut.rename('film.part', 'film'), throwsA(isA<PlaceGone>()));
      places = [placeAt('own')];
      expect(await sut.list(), {'before': 3});
    });

    test('that was wiped has nothing to wait for', () async {
      await sut.append('film', bytes('abc'));
      await sut.list();
      await Directory('${disk.path}/card/titles').delete(recursive: true);
      expect(await sut.list(), {'before': 3});
      expect(sut.away, isEmpty);
    });
  });

  test('says when the disk is full', () async {
    final full = DiskFolder(
      findPlaces: () async => const [TitlePlace(id: '', path: '/dev', free: 0, total: 0)],
      findChosen: () => '',
      measure: (_) async => 0,
    );
    await full.list();
    await expectLater(full.append('full', bytes('x')), throwsA(isA<NoRoomLeft>()));
  }, skip: !File('/dev/full').existsSync());
}
