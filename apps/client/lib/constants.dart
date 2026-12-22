const appName = 'Allsorts';
const appVersion = devBridgeUrl == '' ? '0.1.0' : '0.1.0 (development)';
const sourceAddress = 'github.com/zackpollard/allsorts';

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

/// How long after the last press something counts as chosen rather than passed over.
const restDelay = Duration(milliseconds: 250);

/// How many repeats of a held key it takes to move in larger steps.
const repeatsPerStride = 6;
const refreshDelay = Duration(seconds: 2);

/// How often a panel asks again for what the server does not tell about, such as groups that begin.
const panelRefresh = Duration(seconds: 5);

/// How long to wait before trying a server that did not answer once more.
const retryDelay = Duration(seconds: 5);
const programmeTick = Duration(minutes: 1);
const searchDelay = Duration(milliseconds: 400);
const playbackTick = Duration(milliseconds: 500);
const controlsTimeout = Duration(seconds: 4);
const noticeDuration = Duration(seconds: 4);

/// How long select is down before it counts as held.
const holdDelay = Duration(milliseconds: 500);

/// How long an offer to skip stays while nothing else is shown.
const offerTimeout = Duration(seconds: 8);

/// How often the guide moves its line for now.
const guideTick = Duration(seconds: 20);

/// How often lists of what is on look again by themselves.
const liveTvRefresh = Duration(minutes: 5);
const clockRefresh = Duration(seconds: 5);
const infoRefresh = Duration(seconds: 3);

/// How far one press moves the subtitles in time, and how far while the key is held.
const subtitleStep = Duration(milliseconds: 100);
const heldSubtitleStep = Duration(milliseconds: 500);
const pinLength = 4;
const quickConnectLength = 6;

/// More artists of one song than this would only be in the way.
const artistLinkLimit = 3;
