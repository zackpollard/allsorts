import 'dart:io';

import 'package:client/platform/shared/computer.dart';
import 'package:client/platform/shared/folder_lock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the program around the app, until the test is over.
class PretendComputer {
  PretendComputer({this.answers = const {}}) {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final channel in _channels) {
      messenger.setMockMethodCallHandler(channel, _answer);
    }
    addTearDown(() {
      for (final channel in _channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
      unlockFolders();
      home.deleteSync(recursive: true);
    });
  }

  static const _channels = [Computer.channel, MethodChannel('client/video')];

  /// Of what only one kind of computer is asked.
  final Map<String, Object?> answers;
  final home = Directory.systemTemp.createTempSync('computer');
  final calls = <MethodCall>[];
  PlatformException? refusal;

  Future<Object?> _answer(MethodCall call) async {
    calls.add(call);
    if (refusal case final PlatformException error) {
      throw error;
    }

    return call.method == 'folders'
        ? {'data': '${home.path}/data/app', 'cache': '${home.path}/cache/app'}
        : answers[call.method];
  }
}
