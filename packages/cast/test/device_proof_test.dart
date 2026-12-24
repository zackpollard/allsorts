import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:test/test.dart';

import 'hex.dart';

/// Made by Google's own library, as everything else here.
const _answer =
    '12360a097369676e617475726512066465766963651a0566697273741a067365636f6e6420012a056e6f6e636530013a077265766f6b6564';
const _oldAnswer = '12130a097369676e61747572651206646576696365';

void main() {
  final question = Uint8List.fromList(List.generate(proofQuestionBytes, (index) => index));
  final lineCertificate = Uint8List.fromList('line'.codeUnits);

  DeviceProof read(List<int> data) =>
      DeviceProof.read(Uint8List.fromList(data), question: question, lineCertificate: lineCertificate);

  test('asks as the library of Google does', () {
    expect(DeviceProof.ask(question), hex('0a141210000102030405060708090a0b0c0d0e0f1801'));
  });

  test('has the certificates in their order, and what was signed', () {
    final sut = read(hex(_answer));

    expect(sut.signature, 'signature'.codeUnits);
    expect(sut.certificate, 'device'.codeUnits);
    expect(sut.signers, ['first'.codeUnits, 'second'.codeUnits]);
    expect(sut.answeredQuestion, 'nonce'.codeUnits);
    expect(sut.signed, 'nonceline'.codeUnits);
    expect(sut.isSha256, isTrue);
    expect(sut.revoked, 'revoked'.codeUnits);
  });

  test('knows a device that is too old for questions', () {
    final sut = read(hex(_oldAnswer));

    expect((sut.answeredQuestion, sut.isSha256, sut.revoked), (null, false, null));
    expect(sut.signed, 'line'.codeUnits);
  });

  test('tells its own question from another one and from none', () {
    DeviceProof answer(List<int> asked) => DeviceProof.read(
      Uint8List.fromList(hex(_answer)),
      question: Uint8List.fromList(asked),
      lineCertificate: lineCertificate,
    );

    expect(answer('nonce'.codeUnits).answersQuestion, isTrue);
    expect(answer('other'.codeUnits).answersQuestion, isFalse);
    expect(answer('nonce and more'.codeUnits).answersQuestion, isFalse);
    expect(read(hex(_oldAnswer)).answersQuestion, isFalse);
  });

  for (final (what, data) in <(String, List<int>)>[
    ('an error', hex('1a020801')),
    ('nothing', []),
    ('an answer without a signature', hex('1208')..[1] = 0),
    ('an answer that was cut off', hex(_answer).sublist(0, 20)),
  ]) {
    test('refuses $what', () => expect(() => read(data), throwsA(isA<CastRefused>())));
  }
}
