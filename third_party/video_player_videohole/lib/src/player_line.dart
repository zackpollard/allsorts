// Copyright 2023 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart';

/// Makes the calls to one native player in an isolate of their own, one after the other.
///
/// On a slow connection the player of a TV can take a minute over one of them. Nothing on the screen moves, and no key
/// does anything, while the thread that draws it waits for that.
class PlayerLine {
  final ReceivePort _hello = ReceivePort();
  late final Future<SendPort> _calls;
  bool _isClosed = false;

  /// Told of every call that took longer than [slowCallLimit].
  static void Function(String name, Duration time)? onSlowCall;
  static const Duration slowCallLimit = Duration(milliseconds: 250);

  PlayerLine() {
    _calls = _open();
  }

  Future<SendPort> _open() async {
    await Isolate.spawn(_serve, _hello.sendPort);
    return await _hello.first as SendPort;
  }

  /// What [call] returns. It runs in another isolate, so it can only take along what can be sent there.
  Future<T> run<T>(String name, T Function() call) async {
    if (_isClosed) {
      throw PlatformException(code: 'FFI_CLOSED', message: '$name after the player was closed');
    }

    final SendPort calls = await _calls;
    final answers = ReceivePort();
    calls.send((call, answers.sendPort));
    final (Object? value, String? error, Duration time) = await answers.first as (Object?, String?, Duration);
    if (time > slowCallLimit) {
      onSlowCall?.call(name, time);
    }
    if (error != null) {
      throw PlatformException(code: 'FFI_CALL_FAILED', message: '$name: $error');
    }
    return value as T;
  }

  /// Ends the isolate once everything that was asked for before is over.
  Future<void> close() async {
    _isClosed = true;
    (await _calls).send(null);
  }

  static void _serve(SendPort hello) {
    final calls = ReceivePort();
    hello.send(calls.sendPort);
    calls.listen((Object? message) {
      if (message == null) {
        return calls.close();
      }

      final (Object? Function() call, SendPort answers) = message as (Object? Function(), SendPort);
      final watch = Stopwatch()..start();
      Object? value;
      String? error;
      try {
        value = call();
      } on Object catch (failure) {
        error = '$failure';
      }
      answers.send((value, error, watch.elapsed));
    });
  }
}
