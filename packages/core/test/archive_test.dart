import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'archives.dart';

Future<ZipArchive> open(Uint8List bytes) => ZipArchive.open(MemorySource(bytes));

final throwsDamaged = throwsA(isA<BookException>().having((error) => error.problem, 'problem', BookProblem.damaged));

void main() {
  group('RemoteFile', () {
    final uri = Uri.parse('http://server/Items/b1/File');
    final bytes = Uint8List.fromList([for (var i = 0; i < fileBlockBytes * 5 + 10; i++) i % 251]);

    Future<(RemoteFile, FakeFiles)> newSut({bool isWhole = false}) async {
      final files = FakeFiles({'b1': bytes}, isWhole: isWhole);
      return (await RemoteFile.open(files, uri, authorization: ''), files);
    }

    test('asks once for places close together', () async {
      final (sut, files) = await newSut();

      final parts = [
        await sut.read(fileBlockBytes + 5, fileBlockBytes + 9),
        await sut.read(fileBlockBytes + 100, fileBlockBytes + 120),
        await sut.read(10, 20),
      ];

      expect(parts, [
        bytes.sublist(fileBlockBytes + 5, fileBlockBytes + 9),
        bytes.sublist(fileBlockBytes + 100, fileBlockBytes + 120),
        bytes.sublist(10, 20),
      ]);
      expect(files.reads, [(0, fileBlockBytes), (fileBlockBytes, fileBlockBytes * 2)]);
    });

    test('reads across blocks, up to the last byte', () async {
      final (sut, _) = await newSut();

      expect(
        await sut.read(fileBlockBytes - 3, fileBlockBytes + 3),
        bytes.sublist(fileBlockBytes - 3, fileBlockBytes + 3),
      );
      expect(await sut.read(bytes.length - 20, bytes.length), bytes.sublist(bytes.length - 20));
      expect(await sut.read(7, fileBlockBytes * 4 + 1), bytes.sublist(7, fileBlockBytes * 4 + 1));
      expect(await sut.read(4, 4), isEmpty);
    });

    test('gives the right bytes to many readers at once', () async {
      final (sut, _) = await newSut();
      final random = Random(1);
      final places = [for (var i = 0; i < 200; i++) random.nextInt(bytes.length - 50)];

      final parts = await Future.wait([for (final place in places) sut.read(place, place + 50)]);

      expect(parts, [for (final place in places) bytes.sublist(place, place + 50)]);
    });

    test('keeps a file that only comes whole', () async {
      final (sut, files) = await newSut(isWhole: true);

      expect(
        await sut.read(fileBlockBytes * 3, fileBlockBytes * 3 + 4),
        bytes.sublist(fileBlockBytes * 3, fileBlockBytes * 3 + 4),
      );
      expect(files.reads, hasLength(1));
    });

    for (final (start, end) in [(-1, 4), (9, 5), (0, bytes.length + 1)]) {
      test('refuses the impossible part from $start to $end', () async {
        final (sut, _) = await newSut();

        await expectLater(sut.read(start, end), throwsDamaged);
      });
    }
  });

  group('ZipArchive', () {
    test('reads packed and plain files', () async {
      for (final isDeflated in [true, false]) {
        final sut = await open(newZip({'a/one.txt': 'first', 'two.txt': 'second' * 100}, isDeflated: isDeflated));

        expect(sut.entries.map((entry) => entry.name), ['a/one.txt', 'two.txt']);
        expect(utf8.decode(await sut.read(sut.find('A/One.TXT')!)), 'first');
        expect(utf8.decode(await sut.read(sut.find('two.txt')!)), 'second' * 100);
        expect(sut.find('three.txt'), isNull);
      }
    });

    test('unpacks large files away from this isolate', () async {
      final random = Random(2);
      final bytes = Uint8List.fromList([for (var i = 0; i < 200000; i++) random.nextInt(256)]);
      final sut = await open(newZip({'large': bytes}));

      expect(await sut.read(sut.find('large')!), bytes);
    });

    test('finds its files when something was put in front', () async {
      final sut = await open(newZip({'one.txt': 'first'}, before: List.filled(300, 7)));

      expect(utf8.decode(await sut.read(sut.entries.single)), 'first');
    });

    test('reads the start of a file without unpacking the rest', () async {
      final sut = await open(newZip({'long.txt': 'abcdefgh' * 10000}));

      expect(utf8.decode(await sut.readStart(sut.entries.single, 10)), 'abcdefghab');
    });

    for (final (name, archive) in [
      ('locked', newZip({'one.txt': 'first'}, isLocked: true)),
      ('oddly packed', newZip({'one.txt': 'first'}, method: 14)),
    ]) {
      test('says so when a file is $name', () async {
        final sut = await open(archive);

        await expectLater(
          sut.read(sut.entries.single),
          throwsA(isA<BookException>().having((error) => error.problem, 'problem', BookProblem.protected)),
        );
      });
    }

    test('unpacks what is left of a broken file', () async {
      final text = [for (var i = 0; i < 5000; i++) 'word $i'].join(' ');
      final bytes = newZip({'one.txt': text});
      bytes.fillRange(5000, 5100, 0xff);
      final sut = await open(bytes);

      final result = utf8.decode(await sut.read(sut.entries.single), allowMalformed: true);

      expect(result, startsWith('word 0 word 1 '));
    });

    test('never unpacks more than it is allowed to', () {
      final bomb = newZip({'zeros': Uint8List(1 << 20)});
      final packed = PackedEntry(bytes: Uint8List.sublistView(bomb, 35), isDeflated: true);

      expect(packed.unpack(limit: 1000), hasLength(1000));
    });

    test('refuses what is not an archive, or was cut short', () async {
      final whole = newZip({'one.txt': 'first' * 50});

      for (final bytes in [Uint8List(0), Uint8List(10), Uint8List(70000), whole.sublist(0, whole.length - 30)]) {
        await expectLater(open(bytes), throwsDamaged);
      }
    });

    test('survives damage anywhere', () async {
      final whole = newZip({'one.txt': 'first' * 50, 'two.txt': 'second' * 50});
      final random = Random(3);
      for (var round = 0; round < 3000; round++) {
        final bytes = Uint8List.fromList(whole);
        for (var i = 0; i < 1 + round % 6; i++) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        try {
          final sut = await open(bytes);
          for (final entry in sut.entries) {
            await sut.read(entry);
          }
        } on BookException {
          // The only thing it may throw.
        }
      }
    });
  });
}
