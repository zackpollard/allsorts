import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

/// Has the system put a new version in the place of this one, see `Installer.kt`.
class AndroidInstaller implements AppInstaller {
  const AndroidInstaller(this._file);

  /// Null where somebody else sees to new versions: a shop, or whoever develops this.
  static Future<VersionWay?> findWay() async => switch (await _channel.invokeMethod<String>('findFile')) {
    final String path => VersionInstalled(AndroidInstaller(File(path))),
    null => null,
  };

  static const _channel = MethodChannel('client/installer');

  /// What Linux says when nothing more fits on the disk.
  static const _isFull = 28;

  final File _file;

  @override
  String get ending => '.apk';

  @override
  Future<bool> isPermitted() async => (await _channel.invokeMethod<bool>('isPermitted'))!;

  @override
  Future<PermitPlace> findPermitPlace() async =>
      PermitPlace.values.byName((await _channel.invokeMethod<String>('findPermitPlace'))!);

  @override
  Future<bool> openPermitPage() async => (await _channel.invokeMethod<bool>('openPermitPage'))!;

  @override
  Future<int> getRoom() async => (await _channel.invokeMethod<int>('getRoom'))!;

  @override
  Future<void> keep(Stream<List<int>> bytes) async {
    try {
      final file = await _file.open(mode: FileMode.write);
      try {
        await for (final part in bytes) {
          await file.writeFrom(part);
        }
      } finally {
        await file.close();
      }
    } on FileSystemException catch (error) {
      throw error.osError?.errorCode == _isFull ? const NoRoomLeft() : error;
    }
  }

  @override
  Future<PackageFacts> inspect() async {
    final facts = (await _channel.invokeMapMethod<String, Object?>('inspect'))!;
    return PackageFacts(
      sha256: facts['sha256']! as String,
      version: facts['version']! as String,
      isThisApp: facts['isThisApp']! as bool,
      hasOwnKey: facts['hasOwnKey']! as bool,
      fitsSystem: facts['fitsSystem']! as bool,
    );
  }

  @override
  Future<InstallProblem> install() async =>
      InstallProblem.values.byName((await _channel.invokeMethod<String>('install'))!);

  @override
  Future<void> clear() async {
    await _channel.invokeMethod<void>('callBack');
    if (await _file.exists()) {
      await _file.delete();
    }
  }
}
