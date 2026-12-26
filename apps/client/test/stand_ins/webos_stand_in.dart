import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The way to an LG TV's library for films as it is in the app, compiled for this computer into the [folder], with one of
/// the stand-ins beside this for the library of the TV.
Future<({DynamicLibrary tv, DynamicLibrary app})> openFilms(Directory folder, {required String standIn}) async {
  Future<void> compile(String source, String library) async {
    final result = await Process.run('c++', [
      ...['-std=c++17', '-O1', '-fPIC', '-shared', '-pthread', '-Itest/stand_ins', source],
      ...['-Wl,-soname,$library', '-o', '${folder.path}/$library', '-ldl'],
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  await (compile('test/stand_ins/$standIn', 'libNDL_media.so.1'), compile('webos/runner/films.cc', 'libfilms.so')).wait;
  // The other one finds it by its name, because it is there already.
  final tv = DynamicLibrary.open('${folder.path}/libNDL_media.so.1');
  return (tv: tv, app: DynamicLibrary.open('${folder.path}/libfilms.so'));
}

/// A TV that has a window for every film.
void giveWindows(TestDefaultBinaryMessenger messenger) => messenger.setMockMethodCallHandler(
  const MethodChannel('webos/exported_windows'),
  (call) async => call.method == 'create' ? 'window' : null,
);
