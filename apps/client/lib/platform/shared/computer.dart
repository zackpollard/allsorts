import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import 'closed_files.dart';
import 'file_store.dart';
import 'folder_lock.dart';

/// What the app keeps on a computer.
typedef KeptFiles = ({KeyValueStore store, Directory cache});

/// The computer, reached through the program around the app: `device.cc` on Linux and Windows, `Device.swift` on a Mac.
/// An iPhone or iPad does a part of the same.
class Computer implements OtherApps {
  const Computer(this.logger, {this.close = closeToOthers, this.writing = utf8});

  static const channel = MethodChannel('client/device');

  /// Nothing else leads out of the app. An address of a server could also name a file or a program of this computer.
  static const _webSchemes = {'http', 'https'};

  final Logger logger;

  /// Keeps everyone else who uses this computer out of a file or a folder. Returns false where that cannot be.
  final bool Function(FileSystemEntity entity) close;

  /// See [FileStore.open].
  final Codec<String, List<int>> writing;

  /// Opens what is kept in the folders that the system has for it. Nobody else on this computer can read it.
  Future<KeptFiles> openFolders() async {
    void protect(FileSystemEntity entity) {
      if (!close(entity)) {
        logger.error('Other people on this computer may be able to read what is kept here');
      }
    }

    // The system may understand it again some day, such as when an old password of the account is back.
    void setAside(File file, Object error) {
      // The whole of the error would have a piece of what is in there.
      logger.error('The settings cannot be read, so they start anew', error is FormatException ? error.message : error);
      file.renameSync('${file.path}.unreadable');
    }

    final folders = (await channel.invokeMapMethod<String, String>('folders'))!;
    final data = await Directory(folders['data']!).create(recursive: true);
    // Before anything is read, because a copy that is just closing may still write.
    await lockFolder(data);
    final store = await FileStore.open(data, protect: protect, writing: writing, onUnreadable: setAside);
    // The pictures tell what someone looks at.
    final cache = await Directory(folders['cache']!).create(recursive: true);
    protect(cache);
    return (store: store, cache: cache);
  }

  Future<void> keepScreenOn({required bool isOn}) async {
    try {
      await channel.invokeMethod<void>('keepScreenOn', isOn);
    } on PlatformException catch (error) {
      logger.debug('The screen may go dark: ${error.message}');
    }
  }

  /// In the browser.
  @override
  Future<bool> open(Uri page) async {
    if (!_webSchemes.contains(page.scheme)) {
      return false;
    }

    try {
      await channel.invokeMethod<void>('open', '$page');
      return true;
    } on PlatformException catch (error) {
      logger.debug('No browser opened: ${error.message}');
      return false;
    }
  }
}
