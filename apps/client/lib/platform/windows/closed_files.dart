import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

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
final _findRules = _security
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Int32>, Pointer<Pointer<Uint16>>, Pointer<Int32>),
      int Function(Pointer<Void>, Pointer<Int32>, Pointer<Pointer<Uint16>>, Pointer<Int32>)
    >('GetSecurityDescriptorDacl');
final _getRules = _security
    .lookupFunction<
      Int32 Function(Pointer<Uint16>, Uint32, Pointer<Void>, Uint32, Pointer<Int32>),
      int Function(Pointer<Uint16>, int, Pointer<Void>, int, Pointer<Int32>)
    >('GetFileSecurityW');
final _resetRules = _security
    .lookupFunction<
      Uint32 Function(
        Pointer<Uint16>,
        Int32,
        Uint32,
        Pointer<Void>,
        Pointer<Void>,
        Pointer<Uint16>,
        Pointer<Void>,
        Int32,
        Pointer<Void>,
        Int32,
        Pointer<Void>,
      ),
      int Function(
        Pointer<Uint16>,
        int,
        int,
        Pointer<Void>,
        Pointer<Void>,
        Pointer<Uint16>,
        Pointer<Void>,
        int,
        Pointer<Void>,
        int,
        Pointer<Void>,
      )
    >('TreeResetNamedSecurityInfoW');

/// `TOKEN_QUERY`
const _mayRead = 0x8;

/// `TokenUser`
const _whoseItIs = 1;

/// More than the longest one takes.
const _accountSize = 128;

/// More than ours take. Longer ones are not ours.
const _rulesSize = 1024;

/// `SDDL_REVISION_1`
const _rulesVersion = 1;

/// `SE_FILE_OBJECT`
const _files = 1;

/// `DACL_SECURITY_INFORMATION`
const _whoMayDoWhat = 0x4;

/// `PROTECTED_DACL_SECURITY_INFORMATION`
const _whateverGoesAround = 0x80000000;

/// `ProgressInvokeNever`
const _withoutNews = 1;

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

/// Keeps everyone else who uses this computer out of [entity] and all that is in it, now and later, also those who may
/// manage the computer. Only the system itself stays, for backups and the like. Returns false where that cannot be, as on
/// a disk that knows no accounts.
bool closeToOthers(FileSystemEntity entity) {
  final account = _account;
  if (account == null) {
    return false;
  }

  final passedOn = entity is Directory ? 'OICI' : '';
  final text = 'D:P(A;$passedOn;FA;;;$account)(A;$passedOn;FA;;;SY)';
  return withMemory(sizeOf<Pointer<Void>>(), (memory) {
    final read = memory.cast<Pointer<Void>>();
    if (withText(text, (text) => _readRules(text, _rulesVersion, read, nullptr)) == 0) {
      return false;
    }

    try {
      final rules = _findList(read.value);
      return withText(entity.path, (path) => _hasRules(path, rules) || _giveRules(path, rules));
    } finally {
      release(read.value);
    }
  });
}

/// The rules themselves in what Windows wraps them in. Null when everyone may do everything.
Pointer<Uint16> _findList(Pointer<Void> rules) => withMemory(sizeOf<Pointer<Void>>() + 2 * sizeOf<Int32>(), (memory) {
  final list = memory.cast<Pointer<Uint16>>();
  final ignored = (list + 1).cast<Int32>();
  _findRules(rules, ignored, list, ignored + 1);
  return list.value;
});

/// Going through a folder with thousands of pictures takes a while, so that is only done when someone changed it.
bool _hasRules(Pointer<Uint16> path, Pointer<Uint16> rules) => withMemory(_rulesSize + sizeOf<Int32>(), (memory) {
  final length = (memory.cast<Uint8>() + _rulesSize).cast<Int32>();
  if (_getRules(path, _whoMayDoWhat, memory, _rulesSize, length) == 0) {
    return false;
  }

  final found = _findList(memory);
  return found != nullptr && listEquals(_bytesOf(found), _bytesOf(rules));
});

/// The second number in there says how long all of it is.
List<int> _bytesOf(Pointer<Uint16> rules) => rules.cast<Uint8>().asTypedList(rules[1]);

bool _giveRules(Pointer<Uint16> path, Pointer<Uint16> rules) {
  const information = _whoMayDoWhat | _whateverGoesAround;
  return _resetRules(path, _files, information, nullptr, nullptr, rules, nullptr, 0, nullptr, _withoutNews, nullptr) ==
      0;
}
