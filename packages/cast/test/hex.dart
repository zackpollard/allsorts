import 'dart:typed_data';

Uint8List hex(String digits) =>
    Uint8List.fromList([for (var i = 0; i < digits.length; i += 2) int.parse(digits.substring(i, i + 2), radix: 16)]);
