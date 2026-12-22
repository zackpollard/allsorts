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

/// How much of a long list stays in memory. A screen shows about half a page.
const keptPages = 20;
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

/// How often to look how far the server is with a video that is still being made. More often while it catches up.
const growingListLifetime = Duration(seconds: 10);
const growingListQuickLifetime = Duration(seconds: 2);

/// How long the server may take to get to a point in such a video.
const growingWaitLimit = Duration(seconds: 30);

/// With this many pieces a player starts without running dry. It sees no more of them for the first moment.
const growingStartPieces = 3;
const growingHoldBack = Duration(seconds: 4);

/// Players start this far from the end of such a video. Any closer, they wait for pieces that do not exist yet.
const growingLiveDistance = Duration(seconds: 12);

/// This close to its end, such a video may stand still. After its last piece, the server takes half a minute to say so.
const growingEdge = Duration(seconds: 22);
const growingStallLimit = Duration(seconds: 45);

/// How long someone has to rest before a jump that opens the player again.
const growingSeekRest = Duration(milliseconds: 500);

/// Shown between two episodes.
const upNextCountdown = Duration(seconds: 8);

/// Previous starts the same item again from here on.
const restartLimit = Duration(seconds: 5);

/// Most items one press of Play puts in the queue.
const queueLimit = 300;
const followingLimit = 100;

/// Songs in one instant mix.
const mixLimit = 200;
const artistAlbumLimit = 100;
const topSongLimit = 5;

/// How many songs in a row may fail before the music stops trying.
const brokenSongLimit = 3;

/// Music that was cut off because the app went out of sight carries on by itself when it is
/// back this soon. Later than that, nobody expects a sound.
const musicReturnLimit = Duration(minutes: 10);

/// A stream that played this long was fine, so a failure is worth one more try as it was.
const provenAfter = Duration(seconds: 20);

const musicQualitySteps = [2000000, 1500000, 1000000, 320000, 256000, 192000, 128000, 96000, 64000];

const qualitySteps = [120000000, 60000000, 40000000, 25000000, 15000000, 8000000, 4000000, 2000000];

/// How long the server has to be quiet about recordings before they are looked at again.
const timerQuiet = Duration(milliseconds: 500);

/// A clock that is off by more than this is set by the server's.
const clockTolerance = Duration(minutes: 1);

/// How far ahead a shelf of programmes looks. Without a limit the server searches the whole guide for seconds.
const shelfReach = Duration(hours: 24);
const channelPageSize = 100;
const onNowLimit = 500;
const genreSample = 500;
const upcomingLimit = 50;

/// The guide is asked for in pieces this long. For the server, longer ones cost more than more channels.
const guideBlock = Duration(hours: 4);

/// How long someone can jump over at once where a channel has no guide.
const guideGapStep = Duration(hours: 2);

/// How much time the guide shows at once, and the marks along it.
const guideSpan = Duration(minutes: 150);
const guideStep = Duration(minutes: 30);

/// How long the guide is taken to be right.
const guideLifetime = Duration(minutes: 15);
const guideRetryDelay = Duration(seconds: 10);
const guideRequestLimit = 3;

/// Pieces kept in memory. A screen needs about sixty.
const guideBlockLimit = 600;

/// How long someone has to stay on a channel before it is tuned in, so that passing over one does not.
const channelRest = Duration(milliseconds: 400);

/// Players stay about this far behind a broadcast. Less than this is live.
const liveLag = Duration(seconds: 20);

/// How long a channel can be paused before its tuner goes back.
const livePauseLimit = Duration(hours: 1);

/// How long to wait for another digit of a channel number.
const dialPause = Duration(seconds: 2);
const dialLimit = 6;

/// How long someone has to stay on a page before its theme starts.
const themeDelay = Duration(seconds: 1);

/// How long a theme goes on after its page, in case the next one belongs to the same title.
const themeGrace = Duration(seconds: 2);

/// Below what someone chose to listen to.
const themeVolume = 0.5;
const themeFadeStep = 0.05;
const themeFadePause = Duration(milliseconds: 100);
