import 'dart:typed_data';

import 'cast_exception.dart';
import 'wire.dart';

/// How a device shows that it is a real one: with something signed by a certificate that goes back to Google.
///
/// This only holds what the device answered. Nobody has looked yet whether it is right.
class DeviceProof {
  const DeviceProof._({
    required this.question,
    required this.lineCertificate,
    required this.answeredQuestion,
    required this.signature,
    required this.certificate,
    required this.signers,
    required this.isSha256,
    required this.revoked,
  });

  /// Throws a [CastRefused] when the device has none, or when nobody can read it.
  factory DeviceProof.read(Uint8List data, {required Uint8List question, required Uint8List lineCertificate}) {
    try {
      final message = WireFields(data);
      if (message.bytes(_error) case final Uint8List error) {
        throw CastRefused('No proof, error ${WireFields(error).number(_errorKind) ?? 'without a number'}');
      }

      final answer = WireFields(message.bytes(_answer) ?? Uint8List(0));
      final (signature, certificate) = (answer.bytes(_signature), answer.bytes(_certificate));
      if (signature == null || certificate == null) {
        throw const CastRefused('Proof without a signature');
      }

      return DeviceProof._(
        question: question,
        lineCertificate: lineCertificate,
        answeredQuestion: answer.bytes(_answeredQuestion),
        signature: signature,
        certificate: certificate,
        signers: answer.all(_signers),
        isSha256: answer.number(_hash) == _sha256,
        revoked: answer.bytes(_revoked),
      );
    } on FormatException {
      throw const CastRefused('Damaged proof');
    }
  }

  static const _question = 1, _answer = 2, _error = 3;
  static const _questionBytes = 2, _questionHash = 3, _sha256 = 1;
  static const _signature = 1, _certificate = 2, _signers = 3, _answeredQuestion = 5, _hash = 6, _revoked = 7;
  static const _errorKind = 1;

  /// Asks for a signature under [question], which has to be another one every time.
  static Uint8List ask(Uint8List question) {
    final words = WireWriter()
      ..bytes(_questionBytes, question)
      ..number(_questionHash, _sha256);
    return (WireWriter()..bytes(_question, words.take())).take();
  }

  /// What we asked.
  final Uint8List question;

  /// What the device says it was asked. Old ones leave this out, and then it is not in what they signed either.
  final Uint8List? answeredQuestion;

  /// What the line was opened with. The signature is about this, so nobody in between can pass on that of a real device.
  final Uint8List lineCertificate;

  final Uint8List signature;

  /// Of the device. Belongs to the signature.
  final Uint8List certificate;

  /// Who signed [certificate], and who signed that one. The last is signed by one that only Google has.
  final List<Uint8List> signers;

  /// Otherwise SHA-1, from devices that do not know anything newer.
  final bool isSha256;

  /// Google's list of certificates that no longer count, if the device has one.
  final Uint8List? revoked;

  /// Whether this was made for us just now, and not copied from an earlier time.
  bool get answersQuestion {
    final answered = answeredQuestion;
    return answered != null &&
        answered.length == question.length &&
        answered.indexed.every((byte) => byte.$2 == question[byte.$1]);
  }

  /// What [signature] is about.
  Uint8List get signed =>
      (BytesBuilder()
            ..add(answeredQuestion ?? const [])
            ..add(lineCertificate))
          .takeBytes();
}
