const appName = 'Allsorts';
const appVersion = devBridgeUrl == '' ? '0.1.0' : '0.1.0 (development)';

/// Address of `tool/device/bridge.py` on the developer's PC. Empty in real builds,
/// which removes the bridge from the app.
const devBridgeUrl = String.fromEnvironment('DEV_BRIDGE');

const focusDuration = Duration(milliseconds: 130);
const scrollDuration = Duration(milliseconds: 220);
const routeDuration = Duration(milliseconds: 180);
const backdropDelay = Duration(milliseconds: 300);
const backdropFade = Duration(milliseconds: 400);
const screensaverFade = Duration(milliseconds: 1500);

/// How long the screensaver waits before it asks an empty or silent server for pictures again.
const screensaverRetry = Duration(minutes: 10);
const spinnerDelay = Duration(milliseconds: 400);
const refreshDelay = Duration(seconds: 2);
const searchDelay = Duration(milliseconds: 400);
const playbackTick = Duration(milliseconds: 500);
const controlsTimeout = Duration(seconds: 4);
const noticeDuration = Duration(seconds: 4);
const pinLength = 4;
const quickConnectLength = 6;

/// How long select is down before it counts as held.
const holdDelay = Duration(milliseconds: 500);

/// Seek steps by how long the key has been held.
const seekSteps = [Duration(seconds: 10), Duration(seconds: 30), Duration(minutes: 1), Duration(minutes: 2)];
const repeatsPerSeekStep = 6;
