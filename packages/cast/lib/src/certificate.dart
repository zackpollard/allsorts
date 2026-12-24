import 'dart:typed_data';

import 'der.dart';
import 'digest.dart';
import 'rsa_key.dart';

/// As much of a certificate (X.509, RFC 5280) as it takes to follow one from a Chromecast to Google.
class Certificate {
  Certificate._({
    required this.issuer,
    required this.subject,
    required this.from,
    required this.until,
    required RsaKey? key,
    required Uint8List signed,
    required Digest? digest,
    required Uint8List signature,
    required _Rights rights,
  }) : _key = key,
       _signed = signed,
       _digest = digest,
       _signature = signature,
       _rights = rights;

  /// Throws a [FormatException] when it is damaged.
  factory Certificate.read(Uint8List data) {
    final [signed, kind, signature] = Der.read(data).split(3);
    final fields = signed.parts;
    // Only the oldest have no version.
    if (fields.firstOrNull?.tag == Der.field(0)) {
      fields.removeAt(0);
    }
    if (fields.length < _fewestFields) {
      throw const FormatException('Certificate without all of its parts');
    }

    final [_, innerKind, issuer, dates, subject, key, ...others] = fields;
    if (!isSame(innerKind.whole, kind.whole)) {
      throw const FormatException('Says two ways how it is signed');
    }

    final [from, until] = dates.split(2);
    final extensions = others.where((field) => field.tag == Der.field(3)).firstOrNull;
    return Certificate._(
      issuer: issuer.whole,
      subject: subject.whole,
      from: from.time,
      until: until.time,
      key: RsaKey.read(key),
      signed: signed.whole,
      digest: _findDigest(kind.whole),
      signature: signature.wholeBits,
      rights: _Rights.read(extensions == null ? const [] : Der.read(extensions.content).parts),
    );
  }

  static const _fewestFields = 6;

  /// What is signed with RSA: 1.2.840.113549.1.1.5 and .11, both with a NULL.
  static Digest? _findDigest(Uint8List kind) => switch (kind) {
    [0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, final last, 0x05, 0x00] => switch (last) {
      0x05 => Digest.sha1,
      0x0b => Digest.sha256,
      _ => null,
    },
    _ => null,
  };

  final Uint8List issuer;
  final Uint8List subject;
  final DateTime from;
  final DateTime until;

  /// Null when it is of a kind that no Chromecast is known to have, or too weak.
  final RsaKey? _key;
  final Uint8List _signed;

  /// Null as with [_key].
  final Digest? _digest;
  final Uint8List _signature;
  final _Rights _rights;

  bool isCurrent(DateTime now) => !now.isBefore(from) && !now.isAfter(until);

  /// Whether it can speak for a device.
  bool get maySign => _key != null && _rights.isClear && (_rights.uses ?? 0) & _Rights.signing != 0;

  /// Whether it can speak for others, with so many in between that do as well.
  bool mayIssue({required int below}) =>
      _rights.isClear &&
      _rights.isIssuer &&
      (_rights.uses ?? _Rights.issuing) & _Rights.issuing != 0 &&
      below <= (_rights.mostBelow ?? below);

  bool isIssuedBy(Certificate other) {
    final digest = _digest;
    return digest != null &&
        isSame(issuer, other.subject) &&
        other.hasSigned(_signed, signature: _signature, digest: digest);
  }

  bool hasSigned(Uint8List data, {required Uint8List signature, required Digest digest}) =>
      _key?.hasSigned(data, signature: signature, digest: digest) ?? false;
}

/// What a certificate may be used for.
class _Rights {
  const _Rights._({required this.isIssuer, required this.mostBelow, required this.uses, required this.isClear});

  factory _Rights.read(List<Der> extensions) {
    var isIssuer = false;
    int? mostBelow;
    int? uses;
    var isClear = true;
    final seen = <String>{};
    for (final extension in extensions) {
      final (name, isCritical, value) = switch (extension.parts) {
        [final name, final value] => (name.as(Der.name), false, value.as(Der.bytes)),
        [final name, final critical, final value] => (name.as(Der.name), critical.flag, value.as(Der.bytes)),
        _ => throw const FormatException('Damaged extension'),
      };
      if (!seen.add(name.join('.'))) {
        throw const FormatException('The same extension twice');
      }

      switch (name) {
        // 2.5.29.19, basic constraints.
        case [0x55, 0x1d, 0x13]:
          final parts = Der.read(value).parts;
          isIssuer = parts.isNotEmpty && parts.first.tag == Der.boolean && parts.first.flag;
          mostBelow = parts.length > 1 ? parts[1].number.toInt() : null;
        // 2.5.29.15, key usage.
        case [0x55, 0x1d, 0x0f]:
          uses = switch (Der.read(value).as(Der.bits)) {
            [_, final first, ...] => first,
            _ => 0,
          };
        // 2.5.29.30, name constraints. Published chains have none, so nobody here knows them.
        case [0x55, 0x1d, 0x1e]:
          isClear = false;
        default:
          isClear = isClear && !isCritical;
      }
    }
    return _Rights._(isIssuer: isIssuer, mostBelow: mostBelow, uses: uses, isClear: isClear);
  }

  static const signing = 0x80, issuing = 0x04;

  final bool isIssuer;

  /// How many issuers may stand between this one and a device. Null for any number.
  final int? mostBelow;

  /// What its key is for, as [signing] and [issuing]. Null when it does not say.
  final int? uses;

  /// Whether everything is known here that it wants to be known.
  final bool isClear;
}
