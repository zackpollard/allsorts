@Tags(['look'])
library;

import 'dart:async';

import 'package:client/constants.dart';
import 'package:client/dev/dev_bridge.dart';
import 'package:client/dev/timing.dart';
import 'package:client/i18n.dart';
import 'package:client/start.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'look_app.dart';

/// Runs the app of `look_test.dart` for `tool/device/bridge.py`, until that says `leave`. See `tool/device/run_here.sh`.
///
/// It draws only when something has changed, as on a TV. Nothing is painted, so the times leave that out.
void main() => test('follows the bridge', timeout: Timeout.none, () async {
  _Binding();
  thisDevice = DeviceKind.tv;
  final look = await LookApp.signIn();
  await TestContext.loadRealText();
  // Before this it was a test. Its process says nothing about the start of the app.
  DevBridge(Uri.parse(devBridgeUrl), look.logger).start(beginRun(), launch: const {});
  unawaited(
    startApp(() async {
      mark(Moment.platform);
      await loadStrings(look.services.readingOf(look.services.accounts.active.value));
      return look.services;
    }, logger: look.logger),
  );
  await look.platform.left.future;
  runApp(const SizedBox());
  await look.signOut();
});

/// The one of the app itself, with the screen of a TV.
class _Binding extends WidgetsFlutterBinding {
  @override
  late final TestPlatformDispatcher platformDispatcher =
      TestPlatformDispatcher(platformDispatcher: super.platformDispatcher)
        ..implicitView!.physicalSize = const Size(1920, 1080)
        ..implicitView!.devicePixelRatio = 1.6;
}
