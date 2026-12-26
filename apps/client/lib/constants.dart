const appName = 'Everyfin';
const appVersion = devBridgeUrl == '' ? '0.1.1' : '0.1.1 (development)';
const sourceAddress = 'github.com/zackpollard/everyfin';
const releasesPage = 'https://$sourceAddress/releases';

/// Address of `tool/device/bridge.py` on the developer's PC. Empty in real builds,
/// which removes the bridge from the app.
const devBridgeUrl = String.fromEnvironment('DEV_BRIDGE');

/// How long a device may take to say what it is and to read its settings. After that something is wrong.
const startLimit = Duration(seconds: 30);

/// Longer than this between two pictures shows.
const slowFrame = Duration(milliseconds: 100);

/// A player that takes longer over a question is mentioned in the log, and after a [longCall] also what else goes on.
const slowCall = Duration(milliseconds: 250);
const longCall = Duration(seconds: 1);

/// How often a development build looks whether its threads get to do anything, how long is too long, and when it stops
/// after the last question to the player.
const pulse = Duration(milliseconds: 100);
const longPulse = Duration(milliseconds: 300);
const pulseRest = Duration(seconds: 10);

const focusDuration = Duration(milliseconds: 130);
const scrollDuration = Duration(milliseconds: 220);
const routeDuration = Duration(milliseconds: 180);

/// For a page that moves under a finger.
const pageDuration = Duration(milliseconds: 250);
const shadeDuration = Duration(milliseconds: 400);
const backdropDelay = Duration(milliseconds: 300);
const backdropFade = Duration(milliseconds: 400);
const screensaverFade = Duration(milliseconds: 1500);

/// How long the screensaver waits before it asks an empty or silent server for pictures again.
const screensaverRetry = Duration(minutes: 10);
const spinnerDelay = Duration(milliseconds: 400);

/// How long after the last press something counts as chosen rather than passed over.
const restDelay = Duration(milliseconds: 250);

/// How long after the last change to a quality the server is asked what it makes of that.
const forecastPause = Duration(milliseconds: 400);

/// What the page of a quality keeps free on a phone for what comes of it, why that is something else, and what to do about
/// that, each in two lines.
const forecastHeight = 154.0;

/// How long someone rests on a name that is too long before it runs past.
const runDelay = Duration(seconds: 1);

/// Units of the canvas a second. Slow enough to read along.
const runSpeed = 45;

/// How long the end of the name stays, and how long the way back takes.
const runPause = Duration(milliseconds: 1200);
const runReturn = Duration(milliseconds: 500);

/// How many repeats of a held key it takes to move in larger steps.
const repeatsPerStride = 6;
const refreshDelay = Duration(seconds: 2);

/// How long after the start what is on the device is read, so that nothing comes before the first page. And how often the
/// system is told how far something is that is on its way.
const downloadsDelay = Duration(seconds: 1);
const downloadNewsInterval = Duration(seconds: 1);

/// How often the page of what is here looks how much room there is.
const downloadRoomInterval = Duration(seconds: 10);

/// How long what a download means may take to be known before a sheet opens that waits for it.
const offerPatience = Duration(milliseconds: 400);

/// How often the first page looks whether this is a moment for something that nobody asked for.
const calmTurn = Duration(seconds: 15);

/// How long nobody may have pressed anything for that, so that no press meant for the page answers a question.
const calmDelay = Duration(seconds: 4);

/// How often the page of a title that is under way asks how it stands.
const titleRefresh = Duration(seconds: 30);

/// How often a panel asks again for what the server does not tell about, such as groups that begin.
const panelRefresh = Duration(seconds: 5);

/// How long a search for Chromecasts goes on before it says that there are none. It goes on after that.
const castSearchPatience = Duration(seconds: 8);

/// How long a picture for the whole screen may take to come, and how long nothing may come of any other one. After that
/// the connection is taken for lost.
const pictureLimit = Duration(seconds: 30);
const programmeTick = Duration(minutes: 1);
const searchDelay = Duration(milliseconds: 400);

/// How long a finger that slides over the letters beside a list rests on one until the list goes there.
const letterDelay = Duration(milliseconds: 100);

/// How long after a search for servers at home that found none the next one begins.
const searchAgainDelay = Duration(seconds: 2);
const playbackTick = Duration(milliseconds: 500);
const controlsTimeout = Duration(seconds: 4);
const dimTimeout = Duration(seconds: 5);

/// How far one press goes in an audiobook on a lock screen or in a car, where nobody can look for a place on the line.
const bookSkip = Duration(seconds: 30);

/// How soon after the window came to the front a click on it was only for that.
const arrivalDelay = Duration(milliseconds: 200);

/// How far one notch of a wheel scrolls. A touchpad gets there in small steps.
const wheelNotch = 50.0;
const noticeDuration = Duration(seconds: 4);

/// How long something that a finger took away can be brought back.
const undoDuration = Duration(seconds: 7);

/// How many pixels someone's own picture has on each side. Nobody sees it larger than on the page with everyone, and the
/// server hands it to all devices as it is.
const ownPictureSide = 512;

/// How long the zoom level or the volume shows after a change with the keyboard or the mouse.
const signDuration = Duration(seconds: 2);

/// Who asks the server for a video. It converts one for each name that asks, so the player and everything else here that
/// looks at the same video share this.
const videoAgent = 'Everyfin';

/// How long the TV of LG may take over anything that its player is asked for, and until it has let go of a video. After that the
/// app goes on without the answer.
const filmCallLimit = Duration(seconds: 10);
const filmCloseLimit = Duration(seconds: 10);

/// How long a player may take until a video can start. One that is still being made has a limit of its own.
const defaultPrepareLimit = Duration(seconds: 30);

/// How long select is down before it counts as held.
const holdDelay = Duration(milliseconds: 500);

/// How soon after a press of select another one, on a screen the first has opened, is still meant for the screen before.
const doublePressDelay = Duration(milliseconds: 400);

/// How far apart the two halves of that are when a mouse or a finger makes them.
const doublePressReach = 40.0;

/// How much room a finger needs each way, in points of the screen.
const fingerRoom = 48.0;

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

/// A code counts as another one when the camera has not seen it for so long. It needs some of that to start.
const sameCodeDuration = Duration(seconds: 3);

/// On a narrow page, below its main one.
const buttonsBesideMore = 3;

/// More artists of one song than this would only be in the way.
const artistLinkLimit = 3;

/// Seek steps by how long the key has been held.
const seekSteps = [Duration(seconds: 10), Duration(seconds: 30), Duration(minutes: 1), Duration(minutes: 2)];
const repeatsPerSeekStep = 6;

/// Rows moved at once by how long the key has been held, in lists long enough for it.
const rowSteps = [1, 1, 3, 10, 30, 100, 200];
const repeatsPerRowStep = 6;

/// How often a list asks for the songs it is passing. A held key passes more than anyone reads.
const passingDelay = Duration(milliseconds: 200);

/// How long a mouse has to stay at a place on the timeline before its picture is asked for.
const previewDelay = Duration(milliseconds: 60);

/// How long music may stand still out of sight until the app lets go of it, where the device can bring it back.
const unseenPauseLimit = Duration(minutes: 10);

/// How long the screen of what is playing may stand still before it protects the TV.
const musicRestDelay = Duration(minutes: 5);

/// How long someone may take over one page of a book or another long text, or for typing a code on their phone.
const readingLimit = Duration(minutes: 10);

/// How long the faces of the people on a server are waited for before someone can type their name.
const faceLimit = Duration(seconds: 3);

/// How long the resting picture stays in one place.
const restStep = Duration(seconds: 30);

/// Lyrics follow the song again when nobody has moved through them for this long.
const lyricsReturnDelay = Duration(seconds: 8);
const lyricsScrollDuration = Duration(milliseconds: 450);
