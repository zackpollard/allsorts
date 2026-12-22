import 'package:core/core.dart';
import 'package:test/test.dart';

const _server = 'http://server.example.org:8096';
const _way = '/a/rather/long/way/to/a/server/behind/another/one';
const _more = '/which/its/owner/has/put/there/because/this/address/needs/a/length/in/two/bytes/instead/of/one';
const _end = '/web/#/quickconnect?code=123456';

/// Made by the program `qrencode`, which many use. Each row in hexadecimal, filled up with zeros at its end.
const _known = {
  'tv 123457':
      'fe9bf8 829208 ba4ae8 bacae8 ba72e8 821a08 feabf8 00f800 b75a58 541cf8 ded678 085490 220e10 00b7d0 '
      'fe9a80 82a0b0 ba6a20 ba9310 baab60 8224c8 fec4e0 ',
  '$_server$_end':
      'fec52dbf8 826896a08 ba59ce2e8 ba90212e8 ba87652e8 82d8d6208 feaaaabf8 00c95e800 8beacf7c8 496325170 '
      'a7dfe1c50 9935efc10 7a24eebc8 8c5f41520 33e9ad8f0 197d747c0 ee98dea90 614143470 2fe1e5250 e57be4c18 '
      '4641febc8 e1f905550 1ee10fc30 2536de450 d2b2c7f80 00a5218a0 fecbcaad0 826eec8d8 ba8de6fc0 ba010a2a0 '
      'ba49a77a0 824aed940 fee4ff888 ',
  '$_server$_way$_end':
      'fe93c83f4bf8 825c2fd05208 ba043393d2e8 bac31d4a1ae8 bad59fe77ae8 82a958b58208 feaaaaaaabf8 '
      '00c968f2a800 8bd5dff5c7c8 389cbfa75ea0 6340713e1b10 bd2d027c8c40 7aeeae9de710 a53e5e6a4bf0 '
      'e6814d235b90 d863f0c09518 7e2428b7e700 d8fb153f5ed0 f2d568220a70 f99bb6e1b408 cfd0ffd58f98 '
      '68a4889ed8f0 2acbda864ad0 18ac88c3f898 0fed2fb4bfc0 44a8ef76df50 8b96a2a710b0 5db782788f88 '
      '225a6d0281c0 e8cc772b4810 0ac2572bd9d0 a5f8fa97ab98 43daec428498 4184a776c750 0aa7cfaf5cf0 '
      '79312b15aa98 9b901fa7cf80 00b208f698f0 fe81fad38ac0 8274d8f2a888 baffffd0bfc8 ba761137c0b0 '
      'ba40c2bec6f0 82621d808c80 fedafaa6f488 ',
  '$_server$_way$_more$_end':
      'fe29cbdf84eb3f8 825b38a9ef41208 baabf7afc7cf2e8 bae0ec4679512e8 baa1b7be15e92e8 829d65e332da208 '
      'feaaaaaaaaaabf8 00e7e06295e9000 be11047f0c503e0 38dc59c7d579c48 3fa62b55ba4b250 1da68f46e3ab5e8 '
      'df00e2b77853418 51bb7d63cde9ca8 828238303b1fad0 84496778c7edae0 aff05e071e66258 c9c665d6157c848 '
      '56190500f747310 04a7d55e85fd2f8 3fb692261810518 7935abd29075918 0e56badd7617330 edbdd19be5acff0 '
      'a30a0c260c20650 14f1438b8868ce8 8fdd7afe3bc3fc0 58c49e62a2ed8a0 4aa4462a1836a88 08d10ca3c4f8888 '
      'efb9867e2a82ff0 895c1089e5cde78 9a980b9b5c505d8 b129bea154f5c20 720e37fb3696dd8 383bf290a49b2a0 '
      '06dfb8156832980 813b53ac1471368 bb6c991f76878f0 54ed5b6dc7eb338 7b236e0c2e72f98 95adf7811df8668 '
      '1bd651eefac60b0 6897a0d587f9268 7e45ea7e5a706c0 74aa7fa084f1648 a78a637272d7d50 f91361e3d389e78 '
      '03903d7f1d36fc0 00d3f7e355318e8 fe344feb320fab0 8284b5a3c1cb8e0 bab506ff5b13fd8 baabf93d55e14c0 '
      'bacbb8442b1be40 8253a90fa5aece0 fed0fa0d3e75a90 ',
};

String _write(QrCode code) => [
  for (var y = 0; y < code.size; y++)
    [
      for (var x = 0; x < code.size; x += 4)
        [
          for (var i = x; i < x + 4; i++) i < code.size && code.isDark(i, y) ? 1 : 0,
        ].reduce((digit, bit) => digit * 2 + bit).toRadixString(16),
    ].join(),
].join(' ');

void main() {
  for (final MapEntry(key: text, value: rows) in _known.entries) {
    test('draws $text as others do', () => expect(_write(QrCode(text)), rows.trim()));
  }

  test('grows with the text, up to what fits', () {
    expect(QrCode('').size, 21);
    expect(QrCode('x' * 14).size, 21);
    expect(QrCode('x' * 15).size, 25);
    expect(QrCode('é' * 8).size, 25);
    expect(QrCode('x' * 2331).size, 177);
    expect(() => QrCode('x' * 2332), throwsArgumentError);
  });
}
