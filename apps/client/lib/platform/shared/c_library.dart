import 'dart:convert';
import 'dart:ffi';

/// What every program on Linux has at hand. For the little that Dart itself cannot do.
final cLibrary = DynamicLibrary.process();

final allocate = cLibrary.lookupFunction<Pointer<Void> Function(Size), Pointer<Void> Function(int)>('malloc');
final _release = cLibrary.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

/// Lends [text] to [use] the way C writes it, as bytes that end with a zero.
T withText<T>(String text, T Function(Pointer<Uint8> text) use) {
  final bytes = utf8.encode(text);
  final copy = allocate(bytes.length + 1).cast<Uint8>();
  copy.asTypedList(bytes.length + 1)
    ..setAll(0, bytes)
    ..last = 0;
  try {
    return use(copy);
  } finally {
    _release(copy.cast());
  }
}
