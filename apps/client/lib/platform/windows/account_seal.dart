import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'win32.dart';

/// `DATA_BLOB`
final class _Bytes extends Struct {
  @Uint32()
  external int length;

  external Pointer<Uint8> start;
}

typedef _NativeSeal =
    Int32 Function(
      Pointer<_Bytes>,
      Pointer<Void>,
      Pointer<_Bytes>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Bytes>,
    );
typedef _Seal =
    int Function(Pointer<_Bytes>, Pointer<Void>, Pointer<_Bytes>, Pointer<Void>, Pointer<Void>, int, Pointer<_Bytes>);

/// Windows' own protection of data (DPAPI). The key comes from the password of the account, so nobody can read this from a
/// disk that was taken out, from a backup, or as someone else who may manage this computer.
const accountSeal = _AccountSeal();

class _AccountSeal extends Codec<List<int>, List<int>> {
  const _AccountSeal();

  @override
  Converter<List<int>, List<int>> get encoder => const _SealStep('CryptProtectData');

  @override
  Converter<List<int>, List<int>> get decoder => const _SealStep('CryptUnprotectData');
}

/// Leaves as it is what Windows cannot do, such as in an account without a key, so that nobody loses their settings.
class _SealStep extends Converter<List<int>, List<int>> {
  const _SealStep(this._name);

  /// `CRYPTPROTECT_UI_FORBIDDEN`
  static const _withoutAsking = 0x1;

  static final _library = DynamicLibrary.open('crypt32.dll');

  final String _name;

  @override
  Uint8List convert(List<int> input) {
    final run = _library.lookupFunction<_NativeSeal, _Seal>(_name);
    return withMemory(2 * sizeOf<_Bytes>() + input.length, (memory) {
      final (given, made) = (memory.cast<_Bytes>(), memory.cast<_Bytes>() + 1);
      given.ref
        ..length = input.length
        ..start = (memory.cast<_Bytes>() + 2).cast();
      given.ref.start.asTypedList(input.length).setAll(0, input);
      if (run(given, nullptr, nullptr, nullptr, nullptr, _withoutAsking, made) == 0) {
        return Uint8List.fromList(input);
      }

      final output = Uint8List.fromList(made.ref.start.asTypedList(made.ref.length));
      release(made.ref.start.cast());
      return output;
    });
  }
}
