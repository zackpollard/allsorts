import 'dart:ffi';
import 'dart:typed_data';

import 'package:client/platform/shared/c_library.dart';
import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';

final class _Parameter extends Struct {
  @Int()
  external int type;
  external Pointer<Void> value;
}

/// For what is only listened to.
class NoScreen implements MpvScreen {
  @override
  Future<void> attach(Mpv mpv) async {}

  @override
  void onChange(MpvChanged change) {}

  @override
  void clear() {}
}

/// Has mpv draw into memory, so that a test can look at the picture. Needs an mpv that was started with `vo=libmpv`.
class MemoryScreen implements MpvScreen {
  MemoryScreen(String library) : _library = DynamicLibrary.open(library);

  /// Kinds of parameters, as `third_party/mpv/mpv/render.h` numbers them.
  static const _apiType = 1, _size = 17, _format = 18, _stride = 19, _pointer = 20;

  static const _bytesOfPoint = 4;

  final DynamicLibrary _library;
  late final Pointer<Void> _context;

  @override
  Future<void> attach(Mpv mpv) async {
    final create = _library
        .lookupFunction<
          Int Function(Pointer<Pointer<Void>>, Pointer<Void>, Pointer<_Parameter>),
          int Function(Pointer<Pointer<Void>>, Pointer<Void>, Pointer<_Parameter>)
        >('mpv_render_context_create');
    final made = allocate(sizeOf<Pointer<Void>>()).cast<Pointer<Void>>();
    final result = withText(
      'sw',
      (kind) => create(made, Pointer.fromAddress(mpv.address), _list({_apiType: kind.cast()})),
    );
    if (result < 0) {
      throw StateError('mpv cannot draw into memory: $result');
    }

    _context = made.value;
  }

  @override
  void onChange(MpvChanged change) {}

  @override
  void clear() {}

  MemoryPicture draw(int width, int height) {
    final render = _library
        .lookupFunction<
          Int Function(Pointer<Void>, Pointer<_Parameter>),
          int Function(Pointer<Void>, Pointer<_Parameter>)
        >('mpv_render_context_render');
    final points = allocate(width * height * _bytesOfPoint).cast<Uint8>();
    final result = withText(
      'rgb0',
      (format) => render(
        _context,
        _list({
          _size:
              (allocate(2 * sizeOf<Int>()).cast<Int>()
                    ..[0] = width
                    ..[1] = height)
                  .cast(),
          _format: format.cast(),
          _stride: (allocate(sizeOf<Size>()).cast<Size>()..value = width * _bytesOfPoint).cast(),
          _pointer: points.cast(),
        }),
      ),
    );
    if (result < 0) {
      throw StateError('mpv did not draw: $result');
    }

    return MemoryPicture._(points.asTypedList(width * height * _bytesOfPoint), width: width);
  }

  /// Ends with one that has no type.
  static Pointer<_Parameter> _list(Map<int, Pointer<Void>> parameters) {
    final list = allocate((parameters.length + 1) * sizeOf<_Parameter>()).cast<_Parameter>();
    for (final (index, MapEntry(:key, :value)) in [...parameters.entries, MapEntry(0, nullptr)].indexed) {
      (list + index).ref
        ..type = key
        ..value = value.cast();
    }
    return list;
  }
}

class MemoryPicture {
  const MemoryPicture._(this._points, {required this.width});

  /// Red, green, blue and nothing.
  final Uint8List _points;
  final int width;

  /// The least of its three colours, from 0 to 255.
  int brightnessAt(int x, int y) {
    final start = (y * width + x) * MemoryScreen._bytesOfPoint;
    return _points.sublist(start, start + 3).reduce((least, colour) => colour < least ? colour : least);
  }
}
