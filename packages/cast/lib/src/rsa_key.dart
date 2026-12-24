import 'dart:typed_data';

import 'der.dart';
import 'digest.dart';

/// The half of an RSA key that everybody may have. Tells whether something was signed with the other half, the way
/// RFC 8017 describes it (RSASSA-PKCS1-v1_5).
class RsaKey {
  const RsaKey._(this._modulus, this._exponent);

  /// Out of a certificate. Null when it is of another kind than RSA, or none to rely on.
  static RsaKey? read(Der key) {
    final [kind, numbers] = key.split(2);
    if (!isSame(kind.whole, _rsa)) {
      return null;
    }

    final [modulus, exponent] = Der.read(numbers.wholeBits).split(2);
    return _isSound(modulus.number, exponent.number) ? RsaKey._(modulus.number, exponent.number) : null;
  }

  /// SEQUENCE { 1.2.840.113549.1.1.1, NULL }
  static const _rsa = [0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00];

  /// Shorter ones can be broken. Longer ones only take time, and whoever sends one may want that.
  static const _shortest = 2048, _longest = 4096;
  static const _longestExponent = 32;

  static bool _isSound(BigInt modulus, BigInt exponent) =>
      modulus.bitLength >= _shortest &&
      modulus.bitLength <= _longest &&
      modulus.isOdd &&
      exponent.isOdd &&
      exponent > BigInt.one &&
      exponent.bitLength <= _longestExponent;

  final BigInt _modulus;
  final BigInt _exponent;

  bool hasSigned(Uint8List data, {required Uint8List signature, required Digest digest}) {
    final length = (_modulus.bitLength + 7) ~/ 8;
    if (signature.length != length) {
      return false;
    }

    final number = readNumber(signature);
    if (number >= _modulus) {
      return false;
    }

    // Puts together all that has to come out and compares the whole of it. Those who only looked for the fingerprint in
    // what came out have been deceived.
    final end = [0, ...digest.prefix, ...digest.of(data)];
    final expected = Uint8List(length)
      ..fillRange(0, length, 0xff)
      ..setAll(0, const [0, 1])
      ..setAll(length - end.length, end);
    return number.modPow(_exponent, _modulus) == readNumber(expected);
  }
}
