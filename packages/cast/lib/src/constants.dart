/// Where a Chromecast listens. A group of speakers has a port of its own.
const castPort = 8009;

/// The longest message, without its length. Devices take no longer one, and neither do we.
const longestMessage = 64 * 1024;

/// How often we say that we are still there. A device hangs up on whoever does not.
const pulseInterval = Duration(seconds: 5);

/// So many of our signs of life may stay without any word from the device. Counted and not timed, because a phone that
/// slept in between has not listened either.
const pulsesInVain = 2;

const openLimit = Duration(seconds: 5);
const answerLimit = Duration(seconds: 10);

/// A device may have to wake up first, and gets every page from the internet.
const launchLimit = Duration(seconds: 20);

const proofQuestionBytes = 16;

/// The device itself, on its line. Pages on it have addresses of their own.
const castDevice = 'receiver-0';

const _google = 'urn:x-cast:com.google.cast';
const connectionNamespace = '$_google.tp.connection';
const heartbeatNamespace = '$_google.tp.heartbeat';
const proofNamespace = '$_google.tp.deviceauth';
const deviceNamespace = '$_google.receiver';

/// What every page understands that plays with Google's player.
const mediaNamespace = '$_google.media';
