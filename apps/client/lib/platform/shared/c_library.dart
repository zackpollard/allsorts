import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

/// What every program has at hand. For the little that Dart itself cannot do.
final cLibrary = Platform.isWindows ? DynamicLibrary.open('ucrtbase.dll') : DynamicLibrary.process();

final allocate = cLibrary.lookupFunction<Pointer<Void> Function(Size), Pointer<Void> Function(int)>('malloc');
final _release = cLibrary.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

/// A text of C, up to the zero that ends it.
String readText(Pointer<Uint8> text) {
  var length = 0;
  while (text[length] != 0) {
    length++;
  }
  return utf8.decode(text.asTypedList(length), allowMalformed: true);
}

/// Lends [texts] to [use] as a list that ends with a null.
T withTexts<T>(List<String> texts, T Function(Pointer<Pointer<Uint8>> texts) use) {
  final list = allocate((texts.length + 1) * sizeOf<Pointer<Uint8>>()).cast<Pointer<Uint8>>();
  T lend(int index) {
    if (index == texts.length) {
      list[index] = nullptr;
      return use(list);
    }

    return withText(texts[index], (text) {
      list[index] = text;
      return lend(index + 1);
    });
  }

  try {
    return lend(0);
  } finally {
    _release(list.cast());
  }
}

/// Lends [text] to [use] the way C writes it, as bytes that end with a zero.
T withText<T>(String text, T Function(Pointer<Uint8> text) use) {
  final bytes = utf8.encode(text);
  return withBytes(bytes.length + 1, (copy) {
    copy.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..last = 0;
    return use(copy);
  });
}

/// Lends [size] bytes to [use], with whatever was in them before.
T withBytes<T>(int size, T Function(Pointer<Uint8> bytes) use) {
  final memory = allocate(size);
  try {
    return use(memory.cast());
  } finally {
    _release(memory);
  }
}
