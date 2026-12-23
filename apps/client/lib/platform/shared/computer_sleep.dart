import 'package:flutter/services.dart';

import '../platform.dart';

typedef _Listener = ({Future<void> Function() onSleep, void Function() onWake});

/// Hears from the program around the app when the computer is about to sleep, and when someone woke it:
/// `sleep_watch.cc` on Windows and `SleepWatch.swift` on a Mac. On Linux nothing says so yet.
class ComputerSleep implements SleepWatch {
  ComputerSleep() {
    channel.setMethodCallHandler(_answer);
  }

  static const channel = MethodChannel('client/sleep');

  /// The next person's screen is there before the last one's is gone.
  final _listeners = <_Listener>{};

  @override
  void Function() listen({required Future<void> Function() onSleep, required void Function() onWake}) {
    final listener = (onSleep: onSleep, onWake: onWake);
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  Future<void> _answer(MethodCall call) async {
    final listeners = [..._listeners];
    switch (call.method) {
      case 'sleep':
        await [for (final listener in listeners) listener.onSleep()].wait;
      case 'wake':
        for (final listener in listeners) {
          listener.onWake();
        }
    }
  }
}
