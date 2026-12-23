import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  final bytes = Uint8List.fromList([for (var i = 0; i < fileBlockBytes * 5 + 10; i++) i % 251]);

  Future<(RemoteFile, FakeFiles)> newSut({bool isWhole = false}) async {
    final files = FakeFiles({'b1': bytes}, isWhole: isWhole);
    final client = FakeServer().client();
    return (await RemoteFile.open(files, () => client.resolve('/Items/b1/File'), client: client), files);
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

      await expectLater(sut.read(start, end), throwsA(isA<DamagedFile>()));
    });
  }
}
