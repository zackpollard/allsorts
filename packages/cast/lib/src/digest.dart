import 'dart:typed_data';

/// The fingerprints of data that certificates use, as FIPS 180-4 describes them. Dart has none without a package.
enum Digest {
  sha1(
    start: '67452301efcdab8998badcfe10325476c3d2e1f0',
    // SEQUENCE { SEQUENCE { 1.3.14.3.2.26, NULL }, OCTET STRING of 20 bytes }
    prefix: '3021300906052b0e03021a05000414',
  ),
  sha256(
    start: '6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19',
    // SEQUENCE { SEQUENCE { 2.16.840.1.101.3.4.2.1, NULL }, OCTET STRING of 32 bytes }
    prefix: '3031300d060960864801650304020105000420',
  );

  const Digest({required String start, required String prefix}) : _start = start, _prefix = prefix;

  static const _blockBytes = 64;
  static const _lengthBytes = 8;

  /// Of SHA-256: what is behind the point of the cube roots of the first 64 primes.
  static final _constants = _readWords(
    '428a2f9871374491b5c0fbcfe9b5dba53956c25b59f111f1923f82a4ab1c5ed5'
    'd807aa9812835b01243185be550c7dc372be5d7480deb1fe9bdc06a7c19bf174'
    'e49b69c1efbe47860fc19dc6240ca1cc2de92c6f4a7484aa5cb0a9dc76f988da'
    '983e5152a831c66db00327c8bf597fc7c6e00bf3d5a7914706ca635114292967'
    '27b70a852e1b21384d2c6dfc53380d13650a7354766a0abb81c2c92e92722c85'
    'a2bfe8a1a81a664bc24b8b70c76c51a3d192e819d6990624f40e3585106aa070'
    '19a4c1161e376c082748774c34b0bcb5391c0cb34ed8aa4a5b9cca4f682e6ff3'
    '748f82ee78a5636f84c878148cc7020890befffaa4506cebbef9a3f7c67178f2',
  );

  final String _start;
  final String _prefix;

  /// What stands before the fingerprint where one is signed, so that it says which kind it is.
  Uint8List get prefix => _readHex(_prefix);

  Uint8List of(Uint8List data) {
    final state = _readWords(_start);
    final blocks = ByteData.sublistView(_fill(data));
    for (var offset = 0; offset < blocks.lengthInBytes; offset += _blockBytes) {
      final before = Uint32List.fromList(state);
      this == sha1 ? _mix1(state, blocks, offset) : _mix256(state, blocks, offset);
      for (var i = 0; i < state.length; i++) {
        state[i] += before[i];
      }
    }

    final result = ByteData(state.length * 4);
    state.indexed.forEach(((int, int) word) => result.setUint32(word.$1 * 4, word.$2));
    return result.buffer.asUint8List();
  }

  static Uint8List _readHex(String digits) =>
      Uint8List.fromList([for (var i = 0; i < digits.length; i += 2) int.parse(digits.substring(i, i + 2), radix: 16)]);

  static Uint32List _readWords(String digits) {
    final bytes = ByteData.sublistView(_readHex(digits));
    return Uint32List.fromList([for (var i = 0; i < bytes.lengthInBytes; i += 4) bytes.getUint32(i)]);
  }

  /// Whole blocks, with a mark where [data] ends and how many bits it has at the end.
  static Uint8List _fill(Uint8List data) {
    final blocks = (data.length + 1 + _lengthBytes + _blockBytes - 1) ~/ _blockBytes;
    final filled = Uint8List(blocks * _blockBytes)
      ..setAll(0, data)
      ..[data.length] = 0x80;
    ByteData.sublistView(filled).setUint64(filled.length - _lengthBytes, data.length * 8);
    return filled;
  }

  static int _turnLeft(int word, int bits) => ((word << bits) | (word >>> (32 - bits))) & 0xffffffff;

  static int _turnRight(int word, int bits) => _turnLeft(word, 32 - bits);

  static void _mix1(Uint32List state, ByteData blocks, int offset) {
    final words = Uint32List(80);
    for (var i = 0; i < words.length; i++) {
      words[i] = i < 16
          ? blocks.getUint32(offset + i * 4)
          : _turnLeft(words[i - 3] ^ words[i - 8] ^ words[i - 14] ^ words[i - 16], 1);
    }

    for (final (i, word) in words.indexed) {
      final [a, b, c, d, e] = state;
      final (mixed, constant) = switch (i ~/ 20) {
        0 => ((b & c) | (~b & d), 0x5a827999),
        1 => (b ^ c ^ d, 0x6ed9eba1),
        2 => ((b & c) | (b & d) | (c & d), 0x8f1bbcdc),
        _ => (b ^ c ^ d, 0xca62c1d6),
      };
      state.setAll(0, [_turnLeft(a, 5) + mixed + e + constant + word, a, _turnLeft(b, 30), c, d]);
    }
  }

  static void _mix256(Uint32List state, ByteData blocks, int offset) {
    final words = Uint32List(_constants.length);
    for (var i = 0; i < words.length; i++) {
      if (i < 16) {
        words[i] = blocks.getUint32(offset + i * 4);
        continue;
      }

      final (near, far) = (words[i - 2], words[i - 15]);
      words[i] =
          words[i - 16] +
          (_turnRight(far, 7) ^ _turnRight(far, 18) ^ (far >>> 3)) +
          words[i - 7] +
          (_turnRight(near, 17) ^ _turnRight(near, 19) ^ (near >>> 10));
    }

    for (final (i, word) in words.indexed) {
      final [a, b, c, d, e, f, g, h] = state;
      final first =
          h + (_turnRight(e, 6) ^ _turnRight(e, 11) ^ _turnRight(e, 25)) + ((e & f) ^ (~e & g)) + _constants[i] + word;
      final second = (_turnRight(a, 2) ^ _turnRight(a, 13) ^ _turnRight(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
      state.setAll(0, [first + second, a, b, c, d + first, e, f, g]);
    }
  }
}
