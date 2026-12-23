import 'dart:ffi';
import 'dart:io';

import 'win32.dart';

final _security = DynamicLibrary.open('advapi32.dll');
final _getProcess = kernel.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
final _close = kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _openToken = _security
    .lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<IntPtr>), int Function(int, int, Pointer<IntPtr>)>(
      'OpenProcessToken',
    );
final _readToken = _security
    .lookupFunction<
      Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32, Pointer<Uint32>),
      int Function(int, int, Pointer<Void>, int, Pointer<Uint32>)
    >('GetTokenInformation');
final _nameAccount = _security
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Pointer<Uint16>>),
      int Function(Pointer<Void>, Pointer<Pointer<Uint16>>)
    >('ConvertSidToStringSidW');
final _readRules = _security
    .lookupFunction<
      Int32 Function(Pointer<Uint16>, Uint32, Pointer<Pointer<Void>>, Pointer<Uint32>),
      int Function(Pointer<Uint16>, int, Pointer<Pointer<Void>>, Pointer<Uint32>)
    >('ConvertStringSecurityDescriptorToSecurityDescriptorW');
final _setRules = _security
    .lookupFunction<
      Int32 Function(Pointer<Uint16>, Uint32, Pointer<Void>),
      int Function(Pointer<Uint16>, int, Pointer<Void>)
    >('SetFileSecurityW');

/// `TOKEN_QUERY`
const _mayRead = 0x8;

/// `TokenUser`
const _whoseItIs = 1;

/// More than the longest one takes.
const _accountSize = 128;

/// `SDDL_REVISION_1`
const _rulesVersion = 1;

/// `DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION`: who may do what, whatever goes for the folder around
/// it.
const _onlyTheseRules = 0x80000004;

/// The account that the app runs in, by the number that Windows knows it by. Null when it does not say.
final _account = _findAccount();

String? _findAccount() => withMemory(2 * sizeOf<IntPtr>(), (memory) {
  final (token, length) = (memory.cast<IntPtr>(), memory.cast<IntPtr>() + 1);
  if (_openToken(_getProcess(), _mayRead, token) == 0) {
    return null;
  }

  try {
    return withMemory(_accountSize, (account) {
      final isRead = _readToken(token.value, _whoseItIs, account, _accountSize, length.cast()) != 0;
      // It begins with where the number is.
      return isRead ? _writeNumber(account.cast<Pointer<Void>>().value) : null;
    });
  } finally {
    _close(token.value);
  }
});

String? _writeNumber(Pointer<Void> account) => withMemory(sizeOf<Pointer<Uint16>>(), (memory) {
  final text = memory.cast<Pointer<Uint16>>();
  if (_nameAccount(account, text) == 0) {
    return null;
  }

  final number = readText(text.value);
  release(text.value.cast());
  return number;
});

/// Keeps everyone else who uses this computer out of [entity] and what is made in it, also those who may manage the
/// computer. Only the system itself stays, for backups and the like. Returns false where that cannot be, as on a disk
/// that knows no accounts.
bool closeToOthers(FileSystemEntity entity) {
  final account = _account;
  if (account == null) {
    return false;
  }

  final passedOn = entity is Directory ? 'OICI' : '';
  final rules = 'D:P(A;$passedOn;FA;;;$account)(A;$passedOn;FA;;;SY)';
  return withMemory(sizeOf<Pointer<Void>>(), (memory) {
    final read = memory.cast<Pointer<Void>>();
    if (withText(rules, (rules) => _readRules(rules, _rulesVersion, read, nullptr)) == 0) {
      return false;
    }

    final isDone = withText(entity.path, (path) => _setRules(path, _onlyTheseRules, read.value)) != 0;
    release(read.value);
    return isDone;
  });
}
