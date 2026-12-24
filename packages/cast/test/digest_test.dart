import 'dart:convert';
import 'dart:typed_data';

import 'package:cast/src/digest.dart';
import 'package:test/test.dart';

import 'hex.dart';

/// The examples of FIPS 180 first. The others are from openssl, at lengths where something else begins.
void main() {
  for (final (what, data, sha1, sha256) in [
    (
      'nothing',
      '',
      'da39a3ee5e6b4b0d3255bfef95601890afd80709',
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    ),
    (
      'abc',
      'abc',
      'a9993e364706816aba3e25717850c26c9cd0d89d',
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    ),
    (
      '56 letters',
      'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
      '84983e441c3bd26ebaae4aa1f95129e5e54670f1',
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    ),
    (
      'a million letters',
      'a' * 1000000,
      '34aa973cd4c4daa4f61eeb2bdbad27316534016f',
      'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
    ),
    (
      '55 letters that are the same',
      'a' * 55,
      'c1c8bbdc22796e28c0e15163d20899b65621d65a',
      '9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318',
    ),
    (
      '56 letters that are the same',
      'a' * 56,
      'c2db330f6083854c99d4b5bfb6e8f29f201be699',
      'b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a',
    ),
    (
      '63 letters that are the same',
      'a' * 63,
      '03f09f5b158a7a8cdad920bddc29b81c18a551f5',
      '7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34',
    ),
    (
      '64 letters that are the same',
      'a' * 64,
      '0098ba824b5c16427bd7a1122a5a442a25ec644d',
      'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb',
    ),
    (
      '65 letters that are the same',
      'a' * 65,
      '11655326c708d70319be2610e8a57d9a5b959d3b',
      '635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0',
    ),
  ]) {
    test('knows $what', () {
      final bytes = Uint8List.fromList(utf8.encode(data));

      expect(Digest.sha1.of(bytes), hex(sha1));
      expect(Digest.sha256.of(bytes), hex(sha256));
    });
  }
}
