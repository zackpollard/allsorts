import 'dart:ffi';

import 'win32.dart';

final _getProcess = kernel.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
final _readTimes = kernel
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
      int Function(int, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)
    >('GetProcessTimes');

/// Where the time of Windows begins, which it counts in pieces of 100 ns.
final _beginning = DateTime.utc(1601);

/// When Windows started this program. Null when it does not say.
DateTime? readProcessStart() => withMemory(4 * sizeOf<Uint64>(), (memory) {
  final times = memory.cast<Uint64>();
  final isRead = _readTimes(_getProcess(), times, times + 1, times + 2, times + 3) != 0;
  return isRead ? _beginning.add(Duration(microseconds: times.value ~/ 10)) : null;
});
