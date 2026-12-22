/// Oldest server the generated API is checked against.
const minimumServerVersion = (major: 10, minor: 11);

const defaultHttpPort = 8096;
const connectAttemptTimeout = Duration(seconds: 6);

const quickConnectPollInterval = Duration(seconds: 2);

/// The server hangs up after a minute without a sign of life.
const keepAliveInterval = Duration(seconds: 30);

/// How long to wait before each new attempt to reach the server. The last one repeats.
const reconnectDelays = [Duration(seconds: 1), Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 60)];

const ticksPerMillisecond = 10000;
const shelfLimit = 20;
const pageSize = 60;
const searchLimit = 40;

/// A resume point this close to the start is not worth asking about.
const minimumResumePosition = Duration(seconds: 10);
const progressReportInterval = Duration(seconds: 10);

/// How long the picture may stand still before the quality is lowered.
const stallLimit = Duration(seconds: 15);

/// How long a seek may take before the video is opened again at its target. Now and
/// then the TV's player never finishes one.
const seekLimit = Duration(seconds: 10);

/// How long the next channel waits for the server to be done with the last one.
const tunerReturnLimit = Duration(seconds: 3);

/// Shown between two episodes.
const upNextCountdown = Duration(seconds: 8);

/// Previous starts the same item again from here on.
const restartLimit = Duration(seconds: 5);

/// Most items one press of Play puts in the queue.
const queueLimit = 300;
const followingLimit = 100;

/// A stream that played this long was fine, so a failure is worth one more try as it was.
const provenAfter = Duration(seconds: 20);

const qualitySteps = [120000000, 60000000, 40000000, 25000000, 15000000, 8000000, 4000000, 2000000];
