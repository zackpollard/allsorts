import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:cast/src/der.dart';
import 'package:cast/src/digest.dart';
import 'package:cast/src/wire.dart';

/// Made for these tests. Two keys may share a prime, which no real ones should.
final _primes = [
  for (final digits in const [
    'cea4ebed95dd5fb0089d58d24d1936df0731288e94d4f256c22f4886320378a5'
        'e5d31194d3aa66564ef38eec16acea4eb1ed3fd47f459f9f994fe0d7d723f078'
        '3f486953ddcdb624890bc9f9b271629da6ccb988a253f4f19aaac4a6ed29c551'
        '0a45748d3a51432eec16ae948dd10248724fd5b2c5fc9bc3be12b6c79d9280eb',
    'e1b465bf9f21277aef760bf78bc127982641c09e0cf021589178fdffccf2d576'
        '19016702dc2dd83dd93da309aa29c4da9b7b164b39c92d8d00011b8df48aa22d'
        '0e01f103181460493a776012f20ce54264fc32ebcc1004afdbae8ae00de32383'
        '0f25f463e94fa2897bf1d9549146fb0253b1f84efdece854714bd14db8795bf5',
    'c24f92061638be4a20fd1c0dc9cd8353909f8f2025eb0de56e569a001bbf0d4f'
        'c71b8687f707e12451091a010ff7f534b6d2517fe8ffc81dde006f911403c560'
        '5645e7162d08010041392e11764a6f72a7849bf8632d3eb4bd6693223e9a7b50'
        '206563a79464a45aa0b769cd93faafb48250ebda5755b4277a1b04589f1f5d41',
    'e0ee05c1d68571183fcd13f9acbcb12c3585d973d8088cf801723e0d9514f6bd'
        '0599c67e3750e7d838f95ebc81f93cab492c07746942bc0941ab385326b48c07'
        '464dc826ae1d11ec9a0ab3a0749d4fdddb564fd2cdfd7eefe432182532a1a21e'
        '7e14128f2f6cdbcc92ab222323b5b5a3fd69226c390165ddcca38e2943b61ab3',
  ])
    BigInt.parse(digits, radix: 16),
];

/// Of those who issue certificates, of a device, and of somebody who has nothing to do with them.
final googleKey = PretendedKey(_primes[0], _primes[1]);
final makerKey = PretendedKey(_primes[2], _primes[3]);
final deviceKey = PretendedKey(_primes[0], _primes[2]);
final strangerKey = PretendedKey(_primes[1], _primes[3]);

/// With the smallest exponent there is, which is the easiest to deceive.
final hastyKey = PretendedKey(_primes[0], _primes[3], exponent: 3);

/// Both halves of an RSA key.
class PretendedKey {
  PretendedKey(BigInt first, BigInt second, {int exponent = 65537})
    : modulus = first * second,
      exponent = BigInt.from(exponent),
      _secret = BigInt.from(exponent).modInverse((first - BigInt.one) * (second - BigInt.one));

  static const bytes = 256;

  final BigInt modulus;
  final BigInt exponent;
  final BigInt _secret;

  /// As it stands in a certificate.
  Uint8List get written => writeKey(modulus, exponent);

  Uint8List sign(Uint8List data, {Digest digest = Digest.sha256}) => signBlock([
    ...[0, 1],
    ...List.filled(bytes - 3 - digest.prefix.length - digest.of(data).length, 0xff),
    ...[0, ...digest.prefix, ...digest.of(data)],
  ]);

  /// Signs something that is as long as the key, whatever it is.
  Uint8List signBlock(List<int> block) =>
      writeNumber(readNumber(Uint8List.fromList(block)).modPow(_secret, modulus), length: bytes);
}

Uint8List writeKey(BigInt modulus, BigInt exponent) => writeDer(Der.sequence, [
  ...writeDer(Der.sequence, [
    ...writeDer(Der.name, const [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]),
    ...const [0x05, 0x00],
  ]),
  ...writeDer(Der.bits, [
    0,
    ...writeDer(Der.sequence, [
      for (final number in [modulus, exponent])
        ...writeDer(Der.integer, writeNumber(number, length: number.bitLength ~/ 8 + 1)),
    ]),
  ]),
]);

Uint8List writeNumber(BigInt number, {required int length}) {
  final digits = number.toRadixString(16).padLeft(length * 2, '0');
  return Uint8List.fromList([
    for (var i = 0; i < digits.length; i += 2) int.parse(digits.substring(i, i + 2), radix: 16),
  ]);
}

Uint8List writeDer(int tag, List<int> content) {
  final length = content.length;
  return Uint8List.fromList([
    tag,
    ...switch (length) {
      < 0x80 => [length],
      < 0x100 => [0x81, length],
      _ => [0x82, length >> 8, length & 0xff],
    },
    ...content,
  ]);
}

/// An extension that says [value]. Whoever does not know a critical one may not go on.
Uint8List writeExtension(List<int> name, List<int> value, {bool isCritical = false}) => writeDer(Der.sequence, [
  ...writeDer(Der.name, name),
  if (isCritical) ...writeDer(Der.boolean, const [0xff]),
  ...writeDer(Der.bytes, value),
]);

/// Lets it issue others, with at most so many issuers [below] it.
Uint8List mayIssue({int? below, bool isIssuer = true}) => writeExtension(
  const [0x55, 0x1d, 0x13],
  writeDer(Der.sequence, [
    if (isIssuer) ...writeDer(Der.boolean, const [0xff]),
    if (below != null) ...writeDer(Der.integer, [below]),
  ]),
);

/// Says what its key is for, in the bits of X.509: 0x80 to sign data, 0x04 to sign certificates.
Uint8List isFor(int uses) => writeExtension(const [0x55, 0x1d, 0x0f], writeDer(Der.bits, [0, uses]));

Uint8List newCertificate({
  String subject = 'device',
  PretendedKey? key,
  Uint8List? writtenKey,
  String issuer = 'maker',
  PretendedKey? by,
  DateTime? from,
  DateTime? until,
  List<Uint8List>? extensions,
  Digest digest = Digest.sha256,
  Digest? claimed,
}) {
  Uint8List writeName(String name) => writeDer(Der.sequence, writeDer(Der.name, name.codeUnits));
  Uint8List writeKind(Digest digest) => writeDer(Der.sequence, [
    ...writeDer(Der.name, [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, digest == Digest.sha1 ? 0x05 : 0x0b]),
    ...const [0x05, 0x00],
  ]);
  Uint8List writeTime(DateTime time) =>
      writeDer(Der.longTime, '${time.toIso8601String().replaceAll(RegExp(r'[-:T]|\..*'), '')}Z'.codeUnits);

  final signed = writeDer(Der.sequence, [
    ...writeDer(Der.field(0), writeDer(Der.integer, const [2])),
    ...writeDer(Der.integer, const [1]),
    ...writeKind(claimed ?? digest),
    ...writeName(issuer),
    ...writeDer(Der.sequence, [...writeTime(from ?? DateTime.utc(2020)), ...writeTime(until ?? DateTime.utc(2030))]),
    ...writeName(subject),
    ...writtenKey ?? (key ?? deviceKey).written,
    ...writeDer(
      Der.field(3),
      writeDer(Der.sequence, [
        ...(extensions ?? [isFor(0x80)]).expand((one) => one),
      ]),
    ),
  ]);
  return writeDer(Der.sequence, [
    ...signed,
    ...writeKind(digest),
    ...writeDer(Der.bits, [0, ...(by ?? makerKey).sign(signed, digest: digest)]),
  ]);
}

/// The one who stands for Google.
Uint8List newRoot({int? below, DateTime? until}) => newCertificate(
  subject: 'google',
  key: googleKey,
  issuer: 'google',
  by: googleKey,
  until: until,
  extensions: [
    mayIssue(below: below),
    isFor(0x04),
  ],
);

/// Whom Google lets issue certificates for devices.
Uint8List newMaker({String subject = 'maker', List<Uint8List>? extensions, DateTime? from, DateTime? until}) =>
    newCertificate(
      subject: subject,
      key: makerKey,
      issuer: 'google',
      by: googleKey,
      from: from,
      until: until,
      extensions: extensions ?? [mayIssue(below: 0), isFor(0x04)],
    );

/// What a device says when it is asked for its proof over a line with the certificate [line].
DeviceProof newProof({
  required Uint8List certificate,
  List<Uint8List> signers = const [],
  required Uint8List question,
  required Uint8List line,
  Uint8List? answered,
  required Uint8List signature,
  bool isSha256 = true,
}) {
  final answer = WireWriter()
    ..bytes(1, signature)
    ..bytes(2, certificate);
  for (final signer in signers) {
    answer.bytes(3, signer);
  }
  if (answered != null) {
    answer.bytes(5, answered);
  }
  answer.number(6, isSha256 ? 1 : 0);
  return DeviceProof.read((WireWriter()..bytes(2, answer.take())).take(), question: question, lineCertificate: line);
}
