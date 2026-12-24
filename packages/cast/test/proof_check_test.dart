import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:cast/src/certificate.dart';
import 'package:cast/src/digest.dart';
import 'package:cast/src/google_roots.dart';
import 'package:cast/src/proof_check.dart' show findStanding;
import 'package:cast/src/rsa_key.dart';
import 'package:cast/src/der.dart';
import 'package:test/test.dart';

import 'pretended_google.dart';

/// What stands between lines that say [what] in a file from Google.
List<Uint8List> _readPublished(String file, String what) => [
  for (final match in RegExp(
    '-----BEGIN $what-----(.*?)-----END $what-----',
    dotAll: true,
  ).allMatches(File('../../third_party/openscreen/$file.pem').readAsStringSync()))
    base64.decode(match[1]!.replaceAll(RegExp(r'\s'), '')),
];

List<Uint8List> _readChain(String name) => _readPublished('certificates/$name', 'CERTIFICATE');

final _now = DateTime.utc(2026, 12, 24);
final _question = Uint8List.fromList(List.generate(proofQuestionBytes, (index) => index));

/// What a line lasts, two days before and after.
Uint8List _newLine({DateTime? from, DateTime? until}) => newCertificate(
  subject: 'line',
  issuer: 'line',
  key: strangerKey,
  by: strangerKey,
  from: from ?? _now.subtract(const Duration(days: 2)),
  until: until ?? _now.add(const Duration(days: 2)),
);

Uint8List _join(List<int> first, List<int> second) => Uint8List.fromList([...first, ...second]);

/// A certificate that counts how often somebody looks whether it signed something, which is what takes time.
class _Counted implements Certificate {
  _Counted(this._inner);

  final Certificate _inner;
  int looks = 0;

  @override
  Uint8List get issuer => _inner.issuer;

  @override
  Uint8List get subject => _inner.subject;

  @override
  DateTime get from => _inner.from;

  @override
  DateTime get until => _inner.until;

  @override
  bool get maySign => _inner.maySign;

  @override
  bool isCurrent(DateTime now) => _inner.isCurrent(now);

  @override
  bool mayIssue({required int below}) => _inner.mayIssue(below: below);

  @override
  bool isIssuedBy(Certificate other) => _inner.isIssuedBy(other);

  @override
  bool hasSigned(Uint8List data, {required Uint8List signature, required Digest digest}) {
    looks++;
    return _inner.hasSigned(data, signature: signature, digest: digest);
  }
}

void main() {
  group('the published chains', () {
    final inTime = DateTime.utc(2016, 4);

    for (final (name, date, expected) in [
      ('chromecast_gen1', inTime, ProofFinding.genuine),
      ('chromecast_gen1', _now, ProofFinding.genuine),
      ('chromecast_gen1_reissue', inTime, ProofFinding.genuine),
      ('chromecast_gen1_reissue', _now, ProofFinding.outdated),
      ('chromecast_gen2', inTime, ProofFinding.genuine),
      // The second the Chromecasts of the second generation ran out.
      ('chromecast_gen2', DateTime.utc(2025, 3, 9, 16, 44, 39), ProofFinding.genuine),
      ('chromecast_gen2', DateTime.utc(2025, 3, 9, 16, 44, 40), ProofFinding.outdated),
      ('chromecast_gen2', DateTime.utc(1970), ProofFinding.untimely),
      ('chromecast_audio', inTime, ProofFinding.genuine),
      ('chromecast_audio', _now, ProofFinding.outdated),
      ('vizio', inTime, ProofFinding.genuine),
      // Those of these two televisions last for a year.
      ('vizio', _now, ProofFinding.untimely),
      ('fugu', inTime, ProofFinding.genuine),
      ('fugu', _now, ProofFinding.untimely),
      ('audio_ref_dev_test_chain_3', inTime, ProofFinding.genuine),
      ('unchained', inTime, ProofFinding.unknown),
      ('rsa2048_device_cert', inTime, ProofFinding.unknown),
    ]) {
      test('$name is ${expected.name} on $date', () {
        final [device, ...signers] = [for (final data in _readChain(name)) Certificate.read(data)];

        expect(findStanding(device, signers: signers, now: date, roots: googleRoots), expected);
      });
    }

    // These have the one who stands for Google at their end.
    for (final (name, expected) in [
      ('expired_root', ProofFinding.genuine),
      ('rsa2048_device_cert', ProofFinding.genuine),
      ('rsa1024_device_cert', ProofFinding.unknown),
      ('violates_root_pathlen_constraint', ProofFinding.unknown),
    ]) {
      test('$name is ${expected.name}', () {
        final [device, ...signers, root] = [for (final data in _readChain(name)) Certificate.read(data)];

        expect(findStanding(device, signers: signers, now: inTime, roots: [root]), expected);
      });
    }

    for (final (chain, data) in [
      ('chromecast_gen1', '2ZZBG9_FA8FCA3EF91A'),
      ('chromecast_gen1_reissue', '2ZZBG9_FA8FCA3EF91A'),
      ('audio_ref_dev_test_chain_3', 'AudioReferenceDevTest'),
    ]) {
      for (final isSha256 in [true, false]) {
        test('$chain signed the published words with ${isSha256 ? 'SHA-256' : 'SHA-1'}', () {
          final [device, ...signers] = _readChain(chain);
          final [words] = _readPublished('signeddata/$data', 'MESSAGE');
          final [signature] = _readPublished('signeddata/$data', 'SIGNATURE SHA${isSha256 ? 256 : 1}');
          ProofFinding check(Uint8List words) => checkProof(
            newProof(
              certificate: device,
              signers: signers,
              question: words,
              answered: words,
              line: Uint8List(0),
              signature: signature,
              isSha256: isSha256,
            ),
            now: inTime,
          );

          expect(check(words), ProofFinding.genuine);
          expect(check(_join(words, [0])), ProofFinding.forged);
        });
      }
    }

    test('are nothing any more with a single bit turned', () {
      final chain = _readChain('chromecast_gen2');
      for (final (which, data) in chain.indexed) {
        // Not every one, because it takes a millisecond each.
        for (var bit = which; bit < data.length * 8; bit += 41) {
          final damaged = [...chain];
          damaged[which] = Uint8List.fromList(data)..[bit ~/ 8] ^= 1 << bit % 8;
          final proof = newProof(
            certificate: damaged.first,
            signers: damaged.sublist(1),
            question: _question,
            answered: _question,
            line: Uint8List(0),
            signature: Uint8List(256),
          );

          expect(
            checkProof(proof, now: inTime),
            anyOf(ProofFinding.damaged, ProofFinding.unknown),
            reason: 'certificate $which, bit $bit',
          );
        }
      }
    });
  });

  group('a way to Google', () {
    ProofFinding look(Uint8List device, List<Uint8List> signers, {Uint8List? root, DateTime? now}) => findStanding(
      Certificate.read(device),
      signers: [for (final signer in signers) Certificate.read(signer)],
      now: now ?? _now,
      roots: [Certificate.read(root ?? newRoot(below: 2))],
    );

    /// A device whose certificate is from somebody that the maker lets issue them. The maker may have so many [below] it.
    (Uint8List, List<Uint8List>) newLongWay({int below = 1}) => (
      newCertificate(issuer: 'shop', by: strangerKey),
      [
        newCertificate(subject: 'shop', key: strangerKey, extensions: [mayIssue(below: 0), isFor(0x04)]),
        newMaker(
          extensions: [
            mayIssue(below: below),
            isFor(0x04),
          ],
        ),
      ],
    );

    final device = newCertificate();
    final unknownExtension = writeExtension(const [0x2a, 0x03], const [0x05, 0x00]);
    final unknownDemand = writeExtension(const [0x2a, 0x03], const [0x05, 0x00], isCritical: true);
    final nameLimits = writeExtension(const [0x55, 0x1d, 0x1e], const [0x30, 0x00]);

    for (final (what, certificate, signers) in <(String, Uint8List, List<Uint8List>)>[
      ('over the maker', device, [newMaker()]),
      ('straight', newCertificate(issuer: 'google', by: googleKey), []),
      ('with SHA-1, as old devices have it', newCertificate(digest: Digest.sha1), [newMaker()]),
      ('over two', newLongWay().$1, newLongWay().$2),
      ('over two in another order', newLongWay().$1, [...newLongWay().$2.reversed]),
      ('with some that have nothing to do with it', device, [newRoot(), newCertificate(), newMaker()]),
      (
        'over a maker that does not say what its key is for',
        device,
        [
          newMaker(extensions: [mayIssue()]),
        ],
      ),
      (
        'with something unknown that is not critical',
        device,
        [
          newMaker(extensions: [mayIssue(), unknownExtension]),
        ],
      ),
      ('with another of the maker that has run out', device, [newMaker(until: DateTime.utc(2025)), newMaker()]),
    ]) {
      test('is there $what', () => expect(look(certificate, signers), ProofFinding.genuine));
    }

    for (final (what, certificate, signers) in <(String, Uint8List, List<Uint8List>)>[
      ('without the maker', device, []),
      (
        'when the maker calls itself so and is somebody else',
        device,
        [
          newCertificate(
            subject: 'maker',
            key: strangerKey,
            issuer: 'google',
            by: strangerKey,
            extensions: [mayIssue()],
          ),
        ],
      ),
      ('when somebody else signed for the maker', newCertificate(by: strangerKey), [newMaker()]),
      ('when the names do not match', newCertificate(issuer: 'other'), [newMaker()]),
      (
        'from one device to the next',
        newCertificate(subject: 'fake', key: strangerKey, issuer: 'device', by: deviceKey),
        [device, newMaker()],
      ),
      (
        'over one who may issue nothing',
        device,
        [
          newMaker(extensions: [mayIssue(isIssuer: false), isFor(0x04)]),
        ],
      ),
      (
        'over one who does not say whether they may',
        device,
        [
          newMaker(extensions: [isFor(0x04)]),
        ],
      ),
      (
        'over one whose key is not for that',
        device,
        [
          newMaker(extensions: [mayIssue(), isFor(0x80)]),
        ],
      ),
      ('over more than the first may have below', newLongWay(below: 0).$1, newLongWay(below: 0).$2),
      (
        'when the maker demands something unknown',
        device,
        [
          newMaker(extensions: [mayIssue(), unknownDemand]),
        ],
      ),
      (
        'when the maker is only for some names',
        device,
        [
          newMaker(extensions: [mayIssue(), nameLimits]),
        ],
      ),
      (
        'when the device demands something unknown',
        newCertificate(extensions: [isFor(0x80), unknownDemand]),
        [newMaker()],
      ),
      ('when the key of the device is not for signing', newCertificate(extensions: [isFor(0x20)]), [newMaker()]),
      ('when the device does not say what its key is for', newCertificate(extensions: []), [newMaker()]),
      ('among too many', device, [for (var i = 0; i < 5; i++) newCertificate(), newMaker()]),
    ]) {
      test('is not there $what', () => expect(look(certificate, signers), ProofFinding.unknown));
    }

    test('counts what is below Google itself', () {
      final (certificate, signers) = newLongWay();

      expect(look(certificate, signers, root: newRoot(below: 2)), ProofFinding.genuine);
      expect(look(certificate, signers, root: newRoot(below: 1)), ProofFinding.unknown);
    });

    test('ends among those that sign for each other, and looks at each signature once', () {
      final circle = [
        for (var i = 0; i < 5; i++)
          _Counted(
            Certificate.read(newCertificate(subject: 'maker', key: makerKey, extensions: [mayIssue(), isFor(0x04)])),
          ),
      ];

      expect(
        findStanding(Certificate.read(device), signers: circle, now: _now, roots: [Certificate.read(newRoot())]),
        ProofFinding.unknown,
      );
      // Each of them for the device and for the four others.
      expect([for (final one in circle) one.looks], everyElement(lessThanOrEqualTo(5)));
    });

    const second = Duration(seconds: 1);
    // As Open Screen has them.
    const longLife = Duration(days: 5 * 365), grace = Duration(days: 15 * 365);
    final maker = newMaker(from: DateTime.utc(1980));
    for (final (what, certificate, signers, expected) in <(String, Uint8List, List<Uint8List>, ProofFinding)>[
      ('the device has run out', newCertificate(until: DateTime.utc(2025)), [newMaker()], ProofFinding.outdated),
      ('the maker has run out', device, [newMaker(until: DateTime.utc(2025))], ProofFinding.outdated),
      (
        'the device had just more than five years',
        newCertificate(from: DateTime.utc(2020), until: DateTime.utc(2020).add(longLife + second)),
        [newMaker()],
        ProofFinding.outdated,
      ),
      (
        'the device had five years',
        newCertificate(from: DateTime.utc(2020), until: DateTime.utc(2020).add(longLife)),
        [newMaker()],
        ProofFinding.untimely,
      ),
      (
        'the device ran out years ago',
        newCertificate(from: DateTime.utc(1980), until: _now.subtract(grace)),
        [maker],
        ProofFinding.outdated,
      ),
      (
        'the device ran out too long ago',
        newCertificate(from: DateTime.utc(1980), until: _now.subtract(grace + second)),
        [maker],
        ProofFinding.untimely,
      ),
      (
        'the device was only meant for a year',
        newCertificate(from: DateTime.utc(2023), until: DateTime.utc(2024)),
        [newMaker()],
        ProofFinding.untimely,
      ),
      (
        'the device is only meant for a year, and the maker has run out',
        newCertificate(from: DateTime.utc(2026, 6), until: DateTime.utc(2027, 6)),
        [newMaker(until: DateTime.utc(2026, 9))],
        ProofFinding.untimely,
      ),
      (
        'the time of the device has not come',
        newCertificate(from: DateTime.utc(2027), until: DateTime.utc(2037)),
        [newMaker()],
        ProofFinding.untimely,
      ),
      (
        'the time of the device came after that of the maker',
        newCertificate(from: DateTime.utc(2025)),
        [newMaker(until: DateTime.utc(2025))],
        ProofFinding.untimely,
      ),
      (
        'there is a better maker beside one that is too short',
        device,
        [newMaker(from: DateTime.utc(2024), until: DateTime.utc(2025)), newMaker(until: DateTime.utc(2025))],
        ProofFinding.outdated,
      ),
    ]) {
      test('is ${expected.name} when $what', () => expect(look(certificate, signers), expected));
    }

    test('goes on after the time of Google itself', () {
      expect(look(device, [newMaker()], root: newRoot(until: DateTime.utc(2025))), ProofFinding.genuine);
    });
  });

  group('a proof', () {
    ProofFinding check({
      Uint8List? certificate,
      List<Uint8List>? signers,
      Uint8List? answered,
      bool isAsked = true,
      Uint8List? line,
      Uint8List? signedLine,
      PretendedKey? key,
      Digest digest = Digest.sha256,
      bool isSha256 = true,
      Uint8List Function(Uint8List signature)? change,
    }) {
      final ownLine = line ?? _newLine();
      final answer = isAsked ? answered ?? _question : null;
      final signature = (key ?? deviceKey).sign(_join(answer ?? const [], signedLine ?? ownLine), digest: digest);
      return checkProof(
        newProof(
          certificate: certificate ?? newCertificate(),
          signers: signers ?? [newMaker()],
          question: _question,
          answered: answer,
          line: ownLine,
          signature: change?.call(signature) ?? signature,
          isSha256: isSha256,
        ),
        now: _now,
        roots: [Certificate.read(newRoot())],
      );
    }

    test('of a real device is genuine', () {
      expect(check(), ProofFinding.genuine);
      expect(check(digest: Digest.sha1, isSha256: false), ProofFinding.genuine);
    });

    test('is outdated when a certificate is, and still has to be right', () {
      final old = [newMaker(until: DateTime.utc(2025))];

      expect(check(signers: old), ProofFinding.outdated);
      expect(check(signers: old, key: strangerKey), ProofFinding.forged);
      expect(check(signers: old, answered: Uint8List(16)), ProofFinding.copied);
    });

    test('has to go back to Google when nobody says otherwise', () {
      final proof = newProof(
        certificate: newCertificate(),
        signers: [newMaker()],
        question: _question,
        answered: _question,
        line: _newLine(),
        signature: deviceKey.sign(_join(_question, _newLine())),
      );

      expect(checkProof(proof, now: _now), ProofFinding.unknown);
    });

    test('that somebody in between passes on is forged', () {
      expect(check(signedLine: newCertificate(subject: 'line of the real one')), ProofFinding.forged);
    });

    for (final (what, forge) in <(String, ProofFinding Function())>[
      ('with another key', () => check(key: strangerKey)),
      ('with another fingerprint than it says', () => check(isSha256: false)),
      ('without anything', () => check(change: (_) => Uint8List(0))),
      ('with nothing but zeros', () => check(change: (_) => Uint8List(256))),
      ('with a zero before it', () => check(change: (signature) => _join([0], signature))),
      ('and cut off', () => check(change: (signature) => Uint8List.sublistView(signature, 1))),
      (
        'with a number beyond its key',
        () => check(
          change: (signature) {
            final number = readNumber(signature) + deviceKey.modulus;
            return writeNumber(number, length: number.bitLength > 2048 ? 257 : 256);
          },
        ),
      ),
    ]) {
      test('signed $what is forged', () => expect(forge(), ProofFinding.forged));
    }

    test('that answers another question is copied', () {
      expect(check(answered: Uint8List(proofQuestionBytes)), ProofFinding.copied);
      expect(check(answered: _join(_question, [0])), ProofFinding.copied);
    });

    group('of a device that was not asked', () {
      for (final (what, line, expected) in [
        ('is genuine while its line is new', _newLine(), ProofFinding.genuine),
        (
          'is copied when the line has run out',
          _newLine(until: _now.subtract(const Duration(hours: 1))),
          ProofFinding.copied,
        ),
        (
          'is copied when the line begins later',
          _newLine(from: _now.add(const Duration(hours: 1))),
          ProofFinding.copied,
        ),
        ('is copied when the line lasts for years', _newLine(until: DateTime.utc(2036)), ProofFinding.copied),
        ('is damaged when nobody can read the line', Uint8List.fromList('line'.codeUnits), ProofFinding.damaged),
      ]) {
        test(what, () => expect(check(isAsked: false, line: line), expected));
      }

      test('may say so with nothing in it', () => expect(check(answered: Uint8List(0)), ProofFinding.genuine));
    });

    test('is damaged when a certificate is', () {
      final whole = newCertificate();

      expect(check(certificate: _join(whole, [0])), ProofFinding.damaged);
      for (var end = 0; end < whole.length; end++) {
        expect(check(certificate: Uint8List.sublistView(whole, 0, end)), ProofFinding.damaged, reason: 'cut at $end');
      }
    });

    for (final (what, certificate) in [
      ('says two ways how it is signed', newCertificate(claimed: Digest.sha1)),
      ('says something twice', newCertificate(extensions: [isFor(0x80), isFor(0x80)])),
      ('has an extension without a value', newCertificate(extensions: [writeDer(Der.sequence, const [])])),
    ]) {
      test('is damaged when a certificate $what', () => expect(check(certificate: certificate), ProofFinding.damaged));
    }
  });

  group('a key', () {
    final data = Uint8List.fromList('data'.codeUnits);
    final fingerprint = Digest.sha256.of(data);
    final prefix = Digest.sha256.prefix;

    /// As long as the key, with as many 0xff as fit between [start] and [end].
    List<int> fill(List<int> start, List<int> end) => [
      ...start,
      ...List.filled(PretendedKey.bytes - start.length - end.length, 0xff),
      ...end,
    ];

    test('knows what was signed with its other half', () {
      expect(_hasSigned(hastyKey, data, fill([0, 1], [0, ...prefix, ...fingerprint])), isTrue);
    });

    for (final (what, block) in <(String, List<int>)>[
      (
        'has something behind the fingerprint',
        [
          ...[0, 1],
          ...List.filled(8, 0xff),
          ...[0, ...prefix, ...fingerprint],
          ...List.filled(PretendedKey.bytes - 11 - prefix.length - fingerprint.length, 0),
        ],
      ),
      (
        'is filled with something else',
        [
          ...[0, 1],
          ...List.filled(PretendedKey.bytes - 3 - prefix.length - fingerprint.length, 0xfe),
          ...[0, ...prefix, ...fingerprint],
        ],
      ),
      ('is of another type', fill([0, 2], [0, ...prefix, ...fingerprint])),
      ('does not say which fingerprint it is', fill([0, 1], [0, ...fingerprint])),
      ('says another fingerprint', fill([0, 1], [0, ...Digest.sha1.prefix, ...fingerprint])),
      (
        'leaves out that the fingerprint has no settings',
        fill(
          [0, 1],
          [
            ...[
              0,
              0x30,
              0x2f,
              0x30,
              0x0b,
              0x06,
              0x09,
              0x60,
              0x86,
              0x48,
              0x01,
              0x65,
              0x03,
              0x04,
              0x02,
              0x01,
              0x04,
              0x20,
            ],
            ...fingerprint,
          ],
        ),
      ),
    ]) {
      test('refuses what $what', () => expect(_hasSigned(hastyKey, data, block), isFalse));
    }

    final one = BigInt.one;
    for (final (what, modulus, exponent) in [
      ('is too short', (one << 2046) + one, BigInt.from(65537)),
      ('is so long that it only takes time', (one << 4096) + one, BigInt.from(65537)),
      ('is no product of two primes', deviceKey.modulus + one, BigInt.from(65537)),
      ('changes nothing', deviceKey.modulus, one),
      ('has an even exponent', deviceKey.modulus, BigInt.from(65536)),
      ('has an exponent that only takes time', deviceKey.modulus, (one << 32) + one),
    ]) {
      test('is none when it $what', () => expect(RsaKey.read(Der.read(writeKey(modulus, exponent))), isNull));
    }

    test('of another kind makes no device genuine', () {
      final other = writeDer(Der.sequence, [
        ...writeDer(Der.sequence, writeDer(Der.name, const [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01])),
        ...writeDer(Der.bits, const [0, 4, 1, 2]),
      ]);

      expect(
        findStanding(
          Certificate.read(newCertificate(writtenKey: other)),
          signers: [Certificate.read(newMaker())],
          now: _now,
          roots: [Certificate.read(newRoot())],
        ),
        ProofFinding.unknown,
      );
    });
  });
}

bool _hasSigned(PretendedKey key, Uint8List data, List<int> block) =>
    RsaKey.read(Der.read(key.written))!.hasSigned(data, signature: key.signBlock(block), digest: Digest.sha256);
