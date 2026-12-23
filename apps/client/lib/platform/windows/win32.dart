import 'dart:ffi';

/// For the little of Windows that Dart itself cannot do.
final kernel = DynamicLibrary.open('kernel32.dll');

final _allocate = kernel.lookupFunction<Pointer<Void> Function(Uint32, Size), Pointer<Void> Function(int, int)>(
  'LocalAlloc',
);

/// Also for what Windows hands out in memory of its own.
final release = kernel.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>(
  'LocalFree',
);

/// Lends [size] bytes to [use], all of them zero.
T withMemory<T>(int size, T Function(Pointer<Void> memory) use) {
  const zeroed = 0x40;
  final memory = _allocate(zeroed, size);
  try {
    return use(memory);
  } finally {
    release(memory);
  }
}

/// Lends [text] to [use] the way Windows writes it, with a zero at its end.
T withText<T>(String text, T Function(Pointer<Uint16> text) use) => withMemory((text.length + 1) * 2, (memory) {
  memory.cast<Uint16>().asTypedList(text.length).setAll(0, text.codeUnits);
  return use(memory.cast());
});

/// A text of Windows, up to the zero that ends it.
String readText(Pointer<Uint16> text) {
  var length = 0;
  while (text[length] != 0) {
    length++;
  }
  return String.fromCharCodes(text.asTypedList(length));
}
