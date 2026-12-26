/// Oldest server the generated API is checked against.
const minimumServerVersion = (major: 10, minor: 11);

const defaultHttpPort = 8096;
const connectAttemptTimeout = Duration(seconds: 6);

/// A question that takes longer than this may never be answered, so the other addresses of the server are tried, and
/// again as often while it goes on.
const addressDoubtDelay = Duration(seconds: 2);

/// How long a question that got no answer waits for another address. The server may be gone altogether.
const otherAddressLimit = Duration(seconds: 2);

/// How much later than another one an address at home may answer and still be used.
const betterAddressHeadStart = Duration(milliseconds: 300);

/// The same for the address in use. The server may only be busy.
const sureAddressHeadStart = Duration(seconds: 1);

/// Whoever comes to the device after this long may be someone else. Opening an app again that was out of sight is
/// nearly the same as starting it, which always takes the PIN.
const visitLimit = Duration(minutes: 10);
const lockedReturnLimit = Duration(minutes: 1);

/// Whoever this app sent to another one, such as to a trailer, is not away for this long. The other app takes some
/// seconds to come up.
const errandLimit = Duration(minutes: 15);
const errandStartLimit = Duration(seconds: 30);

/// Longer than nearly every film. Music and slideshows can go on all night, with nobody there any more.
const playingVisitLimit = Duration(hours: 4);

const quickConnectPollInterval = Duration(seconds: 2);

/// How many people one QR code lets in at once. Each of them makes it finer, and so harder to read from afar.
const placesInCode = 6;

/// Our page on the web that has a phone open the app, or the page of the server where there is no app. AndroidManifest.xml
/// and the folder `site` have the same address.
const doorstepAddress = 'https://everyfin.org/in';

/// How long a device waits for more people once one was let in, unless the last one says that these are all.
const moreGuestsLimit = Duration(seconds: 6);

/// How long it shows who was let in when there are several.
const welcomeDelay = Duration(seconds: 2);

/// How long it goes on looking for people that a second phone lets in, and how often. The server keeps the numbers for so
/// long, and tells that phone until then that they are in.
const lateGuestLimit = Duration(minutes: 10);
const lateGuestInterval = Duration(seconds: 5);

/// The server hangs up after a minute without a sign of life.
const keepAliveInterval = Duration(seconds: 30);

/// A sign of life is answered at once. Without an answer in this time the line is dead.
const silenceLimit = Duration(seconds: 10);

/// How long to wait before asking a server that could not be reached once more.
const retryDelay = Duration(seconds: 5);

/// How long to wait before each new attempt to open the event line. The last one repeats.
const reconnectDelays = [Duration(seconds: 1), Duration(seconds: 5), Duration(seconds: 15), Duration(seconds: 30)];

/// A server that has just started refuses ordinary requests for some seconds.
const readyCheckInterval = Duration(seconds: 2);

const ticksPerMillisecond = 10000;

/// How the server writes that no subtitles are chosen.
const noSubtitles = -1;
const shelfLimit = 20;
const musicShelfLimit = 30;
const nextUpLimit = 24;
const genreShelfLimit = 12;

/// How many episodes a page shows under each other before the rest is asked for, and how few are not worth hiding.
const episodesAtOnce = 24;
const fewestFolded = 3;

/// How many of the episodes watched last tell when each series was.
const watchedEpisodeLimit = 200;
const upcomingEpisodeLimit = 100;

/// How many rows of recommendations there are.
const recommendationLimit = 6;

/// How many of the series watched last have others like them suggested.
const suggestedSeriesLimit = 3;

/// With fewer titles than this, a row of suggestions is left out.
const suggestionMinimum = 3;
const homeSuggestionLimit = 4;

/// When a new day starts. An evening that goes on past midnight is still the same one.
const dayStart = Duration(hours: 4);
const pageSize = 60;

/// How much of a long list stays in memory. A screen shows about half a page.
const keptPages = 20;

/// How many long lists stay in memory after someone has left them. A full one takes about 4 MB.
const keptListLimit = 3;
const searchLimit = 40;
const searchHistoryLimit = 10;

/// For how many series the chosen audio and subtitles are remembered.
const seriesMemoryLimit = 100;

/// How many characters of what the app did are kept, and of any one thing. A character takes up to three bytes, and
/// Jellyfin takes reports of up to a million.
const journalLimit = 300000;
const journalEntryLimit = 8000;

/// How many showings of programmes a search looks through.
const showingLimit = 200;

/// Servers refuse addresses much longer than this many IDs make them.
const idsPerRequest = 100;

/// A resume point this close to the start is not worth asking about.
const minimumResumePosition = Duration(seconds: 10);

/// Of anything shorter the server keeps no place. It calls it seen as soon as someone leaves it.
const minimumResumeRuntime = Duration(minutes: 5);
const progressReportInterval = Duration(seconds: 10);

/// How much louder or quieter one press makes it, in percent.
const volumeStep = 5;

/// How long after the last turn of a wheel the new volume is kept, and told to the server.
const volumeRest = Duration(milliseconds: 500);

/// How long the picture may stand still before the quality is lowered.
const stallLimit = Duration(seconds: 15);

/// How long a player may take to say where it is. One that is still reading its way to a place answers only once it is
/// there, and until then the picture stands still.
const positionLimit = Duration(seconds: 1);

/// How long the same picture stays before it counts as standing still.
const standstillLimit = Duration(seconds: 1);

/// A line that is a little too slow stops the picture for a few seconds, again and again. After [mostDroughts] of these
/// within [droughtMemory], the next one lowers the quality as soon as it has lasted for [droughtLimit]. When nothing
/// came in for a [droughtStep], it was a gap in the line instead.
const mostDroughts = 2;
const droughtMemory = Duration(minutes: 5);
const droughtLimit = Duration(seconds: 3);
const droughtStep = Duration(seconds: 1);

/// How long nothing may come in while such a picture waits for more. A video can come in pieces with nothing in between.
const arrivalGapLimit = Duration(seconds: 10);

/// How long anyone waits for a player that closes. Only the next player waits until it is closed, however long that is.
const closingLimit = Duration(seconds: 3);

/// How long a seek may take before the video is opened again at its target. Now and
/// then the TV's player never finishes one.
const seekLimit = Duration(seconds: 10);

/// The same for a video that the server makes while it is watched. For a place it has not got to yet, it starts anew.
const convertedSeekLimit = Duration(seconds: 30);

/// Files that do not say where their pictures start. A player reads around in them until it finds a place, and on a
/// slow line that takes long each time. What the server makes of them says where everything is.
const containersWithoutIndex = {'ts', 'mpegts', 'm2ts', 'mpeg', 'mpg', 'vob', ...containersReadInOrder};

/// In these a player reads everything from the beginning up to the place it is sent to.
const containersReadInOrder = {'flv'};

/// How long a seek in one of [containersWithoutIndex] may take before the server is asked to help.
const lostLimit = Duration(seconds: 5);

/// A seek in one of [containersWithoutIndex] sooner than this after the start is left to the server. By itself the TV's
/// player takes three times as long on a slow line, and hardly less on a fast one.
const knownAfter = Duration(seconds: 10);

/// Two versions of a video whose lengths are further apart than this are not the same film.
const sameCutLimit = Duration(minutes: 1);

const stereoChannels = 2;

/// This far from where it should be, a player is somewhere else. After a jump the picture has to move for this long
/// before the jump counts as made.
const strayLimit = Duration(seconds: 15);
const landedAfter = Duration(seconds: 1);

/// How much later than asked a jump back may end. After one that ended later still, the next try goes at least this
/// much [furtherBack].
const lateLimit = Duration(seconds: 2);
const furtherBack = Duration(seconds: 5);

/// How far the clock of a player may be before the moment at which it says that a piece begins.
const clockSlack = Duration(milliseconds: 500);

/// How far from where it was sent a player ends up, which begins with the next piece. Only when another clock explains it
/// better by more than this, that is the one it goes by. Close to the beginning of a video both would do.
const landingSlack = Duration(seconds: 5);

/// How long a jump waits for the server to say where the pieces of a stream begin.
const pieceListLimit = Duration(seconds: 3);

/// How long someone who looks at how a video comes in waits before asking for that list again.
const pieceListRest = Duration(seconds: 10);

/// How often to ask for a server that went away while something played, and for how long. Later than that, nobody
/// expects a picture or a sound.
const outageCheckInterval = Duration(seconds: 5);
const outageLimit = Duration(minutes: 10);

/// With more than this left, a video that ends was cut off. Two places this close together are the same one.
const cutShortLimit = Duration(minutes: 2);
const samePlace = Duration(seconds: 5);

/// How long signing out, and leaving the app, wait for the server to hear where someone stopped.
const lastReportLimit = Duration(seconds: 3);

/// How long someone waits for the server to open what they want to watch. It may examine a channel for longer.
const openingLimit = Duration(minutes: 3);

/// How long an answer is good that was asked for before anyone needed it. Someone reads about a film before they play it.
const earlyAnswerLifetime = Duration(minutes: 2);

/// How long the next channel waits for the server to be done with the last one.
const tunerReturnLimit = Duration(seconds: 3);

/// The same after the line broke. The server then ends what it was sending by itself, and what is opened before it is
/// done with that ends as well.
const brokenTunerReturnLimit = Duration(seconds: 10);

/// How long a channel that did not open is left alone before it is tried again, and as much longer each time. Whoever
/// sends it may allow one line, and take a moment to notice that the last one is free again.
const refusedChannelRest = Duration(milliseconds: 1500);

/// How many times a channel the server says no to is tried the same way. After that it may be how it is sent.
const refusedChannelTries = 3;

/// How long a list of video pieces may take to come from a server that has it.
const playlistLimit = Duration(seconds: 10);

/// How often to look how far the server is with a video that is still being made. More often while it catches up.
const growingListLifetime = Duration(seconds: 10);
const growingListQuickLifetime = Duration(seconds: 2);

/// How far back to look whether such a video grows as fast as the clock goes on.
const growingPaceSpan = Duration(seconds: 30);

/// Some channels bring several pieces at once and then none for a while. Longer than this, they are late all the same.
const growingBurstLimit = Duration(seconds: 10);

/// How long such a video, or a point in it, may take to come. The first piece of a channel can take 20 seconds.
const growingWaitLimit = Duration(seconds: 60);

/// With this many pieces a player starts without running dry. It sees no more of them for the first moment.
const growingStartPieces = 3;
const growingHoldBack = Duration(seconds: 4);

/// Players start this far from the end of such a video. Any closer, they wait for pieces that do not exist yet.
const growingLiveDistance = Duration(seconds: 12);

/// Players look for new pieces by themselves every few seconds, and refuse to go to what they do not know. After this long
/// they have looked.
const growingNewsSpan = Duration(seconds: 8);

/// This close to its end, such a video may stand still. After its last piece, the server takes half a minute to say so.
const growingEdge = Duration(seconds: 22);
const growingStallLimit = Duration(seconds: 45);

/// How often to look how a video comes in, and how much of the past stays on screen.
const liveStatsRefresh = Duration(seconds: 1);
const liveStatsWindow = Duration(seconds: 60);

/// A player that is full rests for a second or more after each piece, on a line that carries half as much again as the video
/// needs. Looks a second apart can miss all of these rests, because pieces and looks go by the same clock. After this much
/// of a video without one, there are twice as many looks.
const guessLifetime = Duration(seconds: 6);

/// For how long the looks at a video are kept that nobody could make sense of yet.
const liveStatsMemory = Duration(minutes: 10);

/// After longer than this without a look, nobody was looking, and what came in meanwhile says nothing about now.
const liveStatsGap = Duration(seconds: 3);

/// How much of the newest video is weighed to say what it needs.
const liveBitrateSpan = Duration(seconds: 30);

/// How much time an average of what comes in covers at least, once there is that much. Over less than the shorter one,
/// it says more about the last piece than about the line.
const incomingSpan = Duration(seconds: 12);
const shortestIncomingSpan = Duration(seconds: 4);

/// A player that will not go to where such a video should start may still be busy with starting. This long after, it
/// is asked once more. One that does not answer at all plays on from where it is.
const growingSecondTryDelay = Duration(milliseconds: 500);
const growingStartLimit = Duration(seconds: 20);

/// What the network adds to every packet, and how many bits per second still count as nothing coming in.
const lineOverhead = 1.045;
const restingRate = 200000;

/// While nothing comes of a video in pieces, other things still may. As much as this share of what the video needs
/// counts as nothing too.
const restingShare = 0.08;

/// How many bytes have to come after a rest to be a piece of a video, unless a second of it has fewer.
const leastPiece = 250000;

/// How far from the expected moment a piece may come, and how far a count may be from where it begins. Of pieces that
/// come one after another, each comes at the same moment as the one before, give or take [pieceDrift].
const pieceDelay = Duration(seconds: 3);
const pieceDoubt = Duration(seconds: 2);
const pieceDrift = Duration(milliseconds: 1000);

/// For how long pieces have to come when they are due to prove a count wrong, and over how many the bitrate is taken.
const pieceRun = Duration(seconds: 9);
const pieceAverage = Duration(seconds: 40);

/// How much more or less than on average a stretch of a video can need, and how far apart the least and the most that
/// can be there may be before it is better to say nothing. Of a video that the server converts, only the most it may
/// need is known at first.
const knownScenes = (busy: 1.5, quiet: 0.65);
const guessedScenes = (busy: 1.2, quiet: 0.2);
const mostDoubt = Duration(seconds: 12);

/// About how much a player collects before it goes on after it ran dry.
const restartBuffer = Duration(seconds: 5);

/// When this many bytes wait in a connection, whoever reads from it has no room for more. Unless more than [fillingRate]
/// times what the video needs just came in: then it only did not get to it yet.
const fullConnection = 500000;
const fillingRate = 2;

/// For how long a count may say what cannot be, such as full while the player takes all it gets, or empty while the
/// picture moves on. After that, nobody knows.
const countDoubt = Duration(seconds: 5);

/// A server that converts says how far it is, from its first pieces on. After this long without a word it is done. What
/// it said counts for [conversionMemory], which has to be longer, or it would be forgotten before.
const conversionSilence = Duration(seconds: 5);
const conversionMemory = Duration(seconds: 7);

/// When the server has this much more ready than a player wants next, no piece had to wait for the server lately.
const serverLead = Duration(seconds: 10);

/// How long a server that seems to be busy is left alone between two questions about how far it is.
const serverQuestionRest = Duration(seconds: 2);

/// A server that makes less than this of the pictures of a broadcast falls behind it.
const timelyShare = 0.9;

/// How long someone has to rest before a jump that opens the player again.
const growingSeekRest = Duration(milliseconds: 500);

/// From here on a server takes a video for watched. What is left are the credits, or what was recorded too much.
const watchedShare = 0.9;

/// Segments shorter than this are not worth the jump, or the question.
const shortestSkip = Duration(seconds: 1);
const shortestOffer = Duration(seconds: 3);

/// A chapter called "Intro" that is longer than this is a part of the story.
const longestNamedPart = Duration(minutes: 3);

/// Credits that end this close to the end of a video are the last thing in it.
const closingMargin = Duration(seconds: 3);

/// How long before the end the next episode is offered, by how long this one is. Shorter ones get no offer.
const nextOfferLeads = [
  (length: Duration(minutes: 10), lead: Duration(seconds: 30)),
  (length: Duration(minutes: 40), lead: Duration(seconds: 35)),
  (length: Duration(minutes: 50), lead: Duration(seconds: 40)),
];

/// With less time left than this the next episode is announced at the end instead.
const shortestNextOffer = Duration(seconds: 20);

/// A request that took this long was given up on, while the server may still be at it.
const busyServerDelay = Duration(seconds: 20);

/// Whoever turns subtitles on hears after this what the server still has to do for them.
const subtitlePatience = Duration(seconds: 2);

/// How long a player that stands still to read subtitles waits for those of the server, which can have them already.
const subtitleHeadStart = Duration(seconds: 1);

/// How long a video has to run without a hitch before the server is asked for its subtitles as well. Just after its start
/// all that the server and the line can give goes into the picture.
const subtitleRestraint = Duration(seconds: 15);

/// How often to ask for subtitles that the server is still digging up. Each try takes 20 to 30 seconds, and the server
/// reads the whole file for them, which for the largest films takes a quarter of an hour.
const subtitleTries = 60;

/// How far the subtitles may run ahead of the last known position.
const subtitleLookahead = Duration(seconds: 1);

/// How long words stay when their file only says when something else comes, and nothing does.
const openCueLength = Duration(seconds: 8);

/// How much of subtitles that are pictures is read ahead, and kept to go back to. Some hold so much that this many bytes
/// ahead have to do.
const pgsAhead = Duration(seconds: 30);
const pgsKept = Duration(seconds: 30);
const pgsWaiting = 8 * 1024 * 1024;

/// A jump this short is made by reading on. For a longer one it is quicker to look for the place.
const pgsNear = Duration(minutes: 2);

/// How often to try to read on, 5 seconds apart, before giving up on them.
const pgsTries = 12;

/// The largest styled subtitles that are read, and how much of their fonts is kept for a video.
const styledFileBytes = 24 * 1024 * 1024;
const styledFontBytes = 32 * 1024 * 1024;

/// How many letters of styled subtitles are kept that come out of a video as it plays. Of more only those stay that are
/// this close to where it is.
const innerStyledLetters = 6 * 1024 * 1024;
const innerStyledKept = Duration(minutes: 3);

/// How long subtitles wait for their fonts.
const styledFontPatience = Duration(seconds: 8);

/// Shown between two episodes.
const upNextCountdown = Duration(seconds: 8);

/// How long before a sleep timer stops the video or the music it asks, and how much more time there is to have.
const sleepWarning = Duration(minutes: 1);
const sleepExtension = Duration(minutes: 10);

/// A sleep timer that is over for longer than this was not looked at when it should have stopped something.
const sleepGrace = Duration(minutes: 1);

/// Previous starts the same item again from here on.
const restartLimit = Duration(seconds: 5);

/// The number the server gives the season of specials.
const specialsSeason = 0;

/// Most items one press of Play puts in the queue.
const queueLimit = 300;

/// Entries before the chosen one that go into the queue with it, to go back to.
const entriesBefore = 50;
const followingLimit = 100;

/// Songs in one instant mix.
const mixLimit = 200;
const artistAlbumLimit = 100;
const artistSongLimit = 50;

/// How long before its end a song is told which one follows. A slow line needs some time for the beginning of that.
const songLookahead = Duration(seconds: 15);

/// How many songs in a row may fail before the music stops trying.
const brokenSongLimit = 3;

/// Music that was cut off because the app went out of sight carries on by itself when it is
/// back this soon. Later than that, nobody expects a sound.
const musicReturnLimit = Duration(minutes: 10);

/// More than this in one collection would take a TV too long to group.
const collectionLimit = 500;

/// The server says what someone may do with a playlist one at a time. This many are asked about at once.
const playlistRequestLimit = 10;

/// Most titles that somebody can choose to do the same with all of them at once.
const batchLimit = 500;

/// So many of those are on their way to the server at a time.
const batchLanes = 4;

/// A film has a handful of versions at most.
const versionLimit = 6;

/// How much of a video in HDR has to be seen before the screen has to show it as such.
const rangeCheckAfter = Duration(seconds: 1);

/// A stream that played this long was fine, so a failure is worth one more try as it was.
const provenAfter = Duration(seconds: 20);

/// So often the decoder of a device gives up on a video before it is taken for the fault of the video.
const decoderLossLimit = 2;

const musicQualitySteps = [2000000, 1500000, 1000000, 320000, 256000, 192000, 128000, 96000, 64000];

/// How long the server has to be quiet about recordings before they are looked at again.
const timerQuiet = Duration(milliseconds: 500);

/// How far the clock may be from what the server says before it is set again.
const clockTolerance = Duration(seconds: 5);

/// A device whose clock is off by this much has nobody to ask for the time.
const lostClock = Duration(minutes: 5);

/// The server lists a recording only once its library has seen it, some seconds after it began.
const recordingArrivalInterval = Duration(seconds: 2);
const recordingArrivalTries = 5;

/// How far ahead a shelf of programmes looks. Without a limit the server searches the whole guide for seconds.
const shelfReach = Duration(hours: 24);
const programmeListReach = Duration(days: 7);
const channelPageSize = 100;
const onNowLimit = 500;
const genreSample = 500;

/// The guide is asked for in pieces this long. For the server, longer ones cost more than more channels.
const guideBlock = Duration(hours: 4);

/// How long someone can jump over at once where a channel has no guide.
const guideGapStep = Duration(hours: 2);

/// How far the guide goes at least, for as long as the server has not said.
const guideReach = Duration(days: 1);

/// How much time the guide shows at once, and the marks along it.
const guideSpan = Duration(minutes: 150);
const guideStep = Duration(minutes: 30);

/// The hours of today that someone may want to go to at once.
const guideEvening = [20, 22, 24];

/// How far ahead to look for what comes next on a channel.
const nextReach = Duration(hours: 3);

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

/// A digit that comes sooner than this after the one before belongs to the same number, whatever was said about it.
const dialRow = Duration(seconds: 1);
const dialLimit = 6;

/// How long someone has to stay on a page before its theme starts.
const themeDelay = Duration(seconds: 1);

/// How long a theme goes on after its page, in case the next one belongs to the same title.
const themeGrace = Duration(seconds: 2);

/// Below what someone chose to listen to.
const themeVolume = 0.5;
const themeFadeStep = 0.05;
const themeFadePause = Duration(milliseconds: 100);

/// What the sound of a film takes when only that is played. Sound with two channels has all it needs then.
const soundAloneBitrate = 192000;
const soundAloneChannels = 2;

/// How long the picture of a film still comes in once nobody may see it, for whoever only moves the car to another place.
const unseenPictureLimit = Duration(seconds: 10);

/// Where the server can only send the sound together with a picture, that is as small as this and nobody sees it.
const unseenPictureBitrate = 50000;
const unseenPictureWidth = 160;

/// The steps the official apps offer, best first.
const qualitySteps = [
  120000000,
  80000000,
  60000000,
  40000000,
  20000000,
  15000000,
  10000000,
  8000000,
  6000000,
  4000000,
  3000000,
  1500000,
  720000,
  420000,
];

/// The least and the most that somebody can choose who puts a quality together. A film on a phone is watchable with the least.
const leastBitrate = 300000;
const mostBitrate = 120000000;

/// What they begin with where the file has more: enough for a film with 1080 lines.
const usualCustomBitrate = 8000000;

/// Those worth having as what always comes on a device: with more, nothing gets smaller but the largest films.
final downloadQualitySteps = [
  for (final step in qualitySteps)
    if (step <= 20000000) step,
];

/// Those that a video goes through where the quality follows the line. Of 4 Mbit/s the server makes a picture of 720 lines,
/// and of 3 and 6 one of 1080, so nobody would see what that costs.
final automaticQualitySteps = [
  for (final step in qualitySteps)
    if (step != 4000000) step,
];

/// Where someone pays for what comes in, a video begins with this until the line is known: 1.4 GB an hour.
const costlyBitrate = 3000000;

/// The most that a video and a song take there by themselves: 3.6 GB and 0.7 GB an hour. A song from a CD is below that as
/// it is.
const mostCostlyBitrate = 8000000;
const mostCostlyMusicBitrate = 1500000;

/// What a server converts pictures to, the simplest first. Each needs fewer bits than the one before for the same picture, and
/// more work.
const convertedCodecs = ['h264', 'hevc', 'av1'];

/// The sizes worth offering, best first, by the lines of a screen of 16 to 9.
const lineSteps = [2160, 1440, 1080, 720, 480, 360];

/// How much is left of the quality when the connection cannot keep up. A smaller drop would only stall again.
const qualityDrop = 0.75;

/// Downloads to time, smallest first. A line below [enough] shows no more with a larger one.
const speedTests = [
  (size: 500000, enough: 500000),
  (size: 1000000, enough: 20000000),
  (size: 3000000, enough: 50000000),
];
const speedTestLimit = Duration(seconds: 5);
const speedTestLifetime = Duration(hours: 1);

/// How much of a measured speed a video may use.
const usableSpeed = 0.7;

/// The same of a line that has just become too slow, which is measured over [judgedSpan] of too little.
const tightSpeed = 0.9;
const judgedSpan = Duration(seconds: 12);

/// The same where everybody would see that the quality changes for the better.
const seenSpeed = 0.6;

/// How long the pieces are that the server makes of a video. Of one that it only repackages, they are longer.
const pieceLength = Duration(seconds: 3);

/// What waits to be shown is about to run out when it would last no longer than this. Where the player has to be opened
/// again for another quality, it loses all of that, so there it waits for as long as it can: until no more is left than what
/// is watched while the other one gets ready, and never with more than [mostReserve].
const dryLimit = Duration(seconds: 25);
const mostReserve = Duration(seconds: 20);

/// How many pieces of another quality are on this device before the player is opened again for it.
const piecesBeforeChange = 2;

/// The most room that these may take. On a line that carries more, a piece comes in time without that.
const mostBytesBeforeChange = 24 * 1024 * 1024;

/// How long a server takes to begin to convert and to make the first piece, until one has shown it: 4.2 to 4.7 seconds for
/// a film in 1080p on a PC that has other work too. No server that is only busy for a while is given more than the most.
const firstChangeWork = Duration(seconds: 5);
const mostChangeWork = Duration(seconds: 20);

/// How long the server may take to begin to hand out a piece that it still has to make.
const pieceLimit = Duration(seconds: 30);

/// What each piece takes in the list of them, in bits.
const pieceEntryBits = 850 * 8;

/// With less than this left, the picture stops before the next look.
const nearlyDry = Duration(seconds: 1);

/// How much has to wait to be shown, and for how long, before a video may take more of the line. What the line has shown
/// to carry is taken over [shownSpan].
const roomLimit = Duration(seconds: 15);
const roomSpan = Duration(seconds: 10);
const shownSpan = Duration(minutes: 1);

/// How long a quality stays before a better one, where nobody sees it change: the first, any other, and one that the line
/// forced on it. And where the picture is gone for a moment, which also takes more room on the line: [seenSpeed].
const firstClimbRest = Duration(seconds: 8);
const climbRest = Duration(seconds: 30);
const fallRest = Duration(minutes: 1);
const seenClimbRest = Duration(minutes: 5);
const tryRest = Duration(minutes: 1);

/// How long a quality rests that was too much for the line. Twice as long each time, up to [mostDoublings] times.
const tooMuchRest = Duration(minutes: 5);
const mostDoublings = 3;

/// Where a quality needs no more than this of what the line carries by now, it is another line than the one that was too slow.
const plentySpeed = 0.25;

/// How long the server still has a video ready in the quality that was left, while the player gets the rest of its last
/// piece.
const leftQualityRest = Duration(seconds: 10);

const defaultSkipForward = Duration(seconds: 30);
const defaultSkipBack = Duration(seconds: 10);

/// How long the hand has to rest before the video follows the mark on the timeline. A file is there in a moment, but what
/// the server converts starts anew for every jump. After holding the key someone is still looking for the place.
const fileScrubDelay = Duration(milliseconds: 400);
const scrubDelay = Duration(milliseconds: 700);
const heldScrubDelay = Duration(milliseconds: 1500);

/// While the key is held each step doubles after this many, this often.
const repeatsPerScrubStep = 6;
const scrubDoublings = 4;

/// Holding the key takes at least this many steps for a whole video.
const fewestScrubSteps = 60;

/// The timeline stops this long before the end, because the end itself would start the next video.
const scrubMargin = Duration(seconds: 2);

/// How much of the way from one chapter to the next pulls a hand on the timeline to the nearer one.
const largestPull = 0.25;

/// The server looks for a new file by itself, a while after it was saved.
const subtitleArrivalInterval = Duration(seconds: 1);
const subtitleArrivalTries = 15;

/// Files on the server are read in pieces of this size, and this many are remembered.
const fileBlockBytes = 128 * 1024;
const fileBlocksKept = 32;

/// Most a TV can hold of a file from a server that only offers it whole.
const wholeFileLimit = 96 * 1024 * 1024;

/// Archives beyond these are broken or made to do harm.
const archiveEntryLimit = 20000;
const archiveDirectoryLimit = 8 * 1024 * 1024;
const unpackedLimit = 64 * 1024 * 1024;

/// How the official apps count: a page of a comic, and the whole of a book of text.
const ticksPerPage = 10000;
const textBookTicks = 10000000;

/// How often a place in a book is saved while something else plays.
const quietSaveInterval = Duration(seconds: 20);

/// How many are asked for at once when only their IDs matter.
const idPageSize = 500;

/// Measurements of the server's clock before following a group, and how many of the latest are kept.
const clockStartMeasurements = 3;
const clockMeasurements = 8;
const clockInterval = Duration(minutes: 1);

/// How long a group may take to answer.
const groupAnswerLimit = Duration(seconds: 5);

/// A new queue that the group has not taken after this time was refused.
const groupQueueLimit = Duration(seconds: 3);

/// A group that was lost with the connection is joined again only for so long, and only so often.
const groupReturnLimit = Duration(minutes: 10);
const groupReturns = 3;

/// The server accepts being this far from where a group should be.
const groupTolerance = Duration(milliseconds: 500);

/// Quick presses of a seek key reach the group as one.
const groupSeekRest = Duration(milliseconds: 400);

/// After this long without a picture, on top of the second it takes to notice, a group is asked to wait.
const groupPatience = Duration(seconds: 2);

/// Time to let playing settle before looking how far apart a group is.
const catchUpDelay = Duration(milliseconds: 1500);
const catchUpInterval = Duration(seconds: 5);

/// Two skips that did not help are not worth a third for a while.
const catchUpAttempts = 2;
const catchUpBreak = Duration(minutes: 1);

/// What fits into the address of a request, which is how a queue gets to another device.
const remoteQueueLimit = 150;

/// How long another device may take to do as it is told, and to start playing.
const remoteAnswerLimit = Duration(seconds: 3);
const remoteStartLimit = Duration(seconds: 6);

/// Players tell every ten seconds where they are. One that says nothing for longer has not done as it was told.
const remoteSilenceLimit = Duration(seconds: 12);

/// How long another device may play nothing before that counts. Between two episodes it does for a moment.
const remoteGapLimit = Duration(seconds: 3);

/// The same while a phone in a pocket shows what plays there, and something else may follow. The server may have to convert
/// that first, and what a phone has taken from its lock screen it does not put back while nobody looks.
const remoteNextLimit = Duration(seconds: 45);

/// Closer than this it has got to where it was sent.
const remoteSeekTolerance = Duration(seconds: 3);

/// How often to ask after another device that the server does not talk about by itself.
const remoteLookInterval = Duration(seconds: 2);

/// A device gone for this long will not be back in a moment.
const remoteAbsenceLimit = Duration(seconds: 12);

/// The page for Chromecasts that Jellyfin has published, for servers that name none.
const jellyfinCastPage = 'F007D354';

/// The most that a Chromecast gets in bits per second when nobody has chosen that. Without a number the page measures
/// one by itself, and gets it wrong.
const castBitrate = 100 * 1000 * 1000;

/// A film of which nothing has come for this long is asked for once more with this limit, when it has more than that. A
/// server that cannot convert 4K in time often manages the 1080p that it makes of so little.
const castLessDelay = Duration(seconds: 12);
const castLessBitrate = 10 * 1000 * 1000;

/// The first piece of a film in 4K is there 3 to 6 seconds after its first picture. So a server without that one after
/// this long hardly has it by [castLessDelay].
const castStruggleDelay = Duration(seconds: 8);
const castLessWidth = 1920;

/// The page of a Chromecast does not hear the first words after its start, so it is told the same again until it says
/// something, and at most so many times.
const castAgainInterval = Duration(seconds: 2);
const castTries = 8;

/// A page that has heard what it should play has begun with that long ago. It is told only once more, because it begins
/// anew each time.
const castInsistDelay = Duration(seconds: 8);

/// As many titles as fit into one message to a device, with room to spare.
const castQueueLimit = 500;

/// After this long people should hear that nothing has come yet.
const castPatience = Duration(seconds: 25);

/// A page that has not even begun with something after this long does not get to the server.
const castTakeLimit = Duration(seconds: 10);

/// How often to look after a film that does not move yet.
const castBeat = Duration(seconds: 1);

/// The page tells four times a second where a film is.
const castTellInterval = Duration(seconds: 1);

/// What ends before it got this far has not really begun.
const castMoved = Duration(seconds: 1);

/// How long a page may take to stop a film, and the server to hear of that. What it converts takes it two seconds.
const castStopLimit = Duration(seconds: 3);

/// The page of a Chromecast answers within a fifth of a second, but not at all while its player loads a film. So one that
/// has said nothing for this long does that. The player gives up after 42 seconds, so one that is silent for longer than
/// that says nothing any more.
const castSilence = Duration(seconds: 1);
const castSilenceLimit = Duration(seconds: 60);

/// How often to ask for the page of a Chromecast again when that refuses it, and for how long. It does so for a fifth of
/// a second after the end of the last one.
const castLaunchInterval = Duration(milliseconds: 250);
const castLaunchLimit = Duration(seconds: 5);

/// How long it takes at most until the server knows of a film that has begun.
const castSettle = Duration(seconds: 1);

/// How long the page of a Chromecast may take to tell the server where a film stopped, and how often to ask.
const castReportLimit = Duration(seconds: 5);
const castReportInterval = Duration(milliseconds: 100);

/// The server still answers what a player has asked for and given up since. Each of these requests begins the conversion
/// anew a fifth of a second after its end. So it is ended again after this long, and so many times, with twice the pause
/// each time.
const castEndInterval = Duration(milliseconds: 250);
const castEndTries = 6;

/// How often to tell the server of a stop that it did not take from the page. What the page said just before may arrive
/// after that, and then the title is on again.
const castReportTries = 3;

/// How to get back a line to a Chromecast that was cut, which on a phone happens each time it sleeps. The pause is that
/// between two tries.
const castComebackPause = Duration(seconds: 2);
const castComebackTries = 6;

/// What a device counts for its media controls is right for as long as it is off by less than this.
const controlsTolerance = Duration(seconds: 1);

/// How wide the picture on them is. No device shows a larger one.
const controlsPictureWidth = 600;

/// Where Seerr usually is.
const seerrPort = 5055;

/// How long to wait for it: when nobody knows whether it is there, for a search, for most things, and for what makes it
/// ask others first. What changes something is only given up on when it surely got lost.
const seerrLookTimeout = Duration(seconds: 3);
const seerrSearchTimeout = Duration(seconds: 8);
const seerrTimeout = Duration(seconds: 10);
const seerrSlowTimeout = Duration(seconds: 20);
const seerrActTimeout = Duration(seconds: 20);

/// How many of its pages to ask for before a list ends that has little left once everything is left out that should be.
const gatherLimit = 10;

/// How many titles to ask for at once when each needs a question of its own, so that there is room for everything else.
const titlesAtOnce = 4;

/// How long the rows of what there is elsewhere are good for, and the number of requests that wait.
const discoverLife = Duration(minutes: 10);
const waitingLife = Duration(minutes: 5);

/// How long someone hears of what has arrived, or was declined.
const recentRequestAge = Duration(days: 14);

/// TMDB has no more pages of a list than this, whatever it says.
const tmdbPageLimit = 500;

/// How much of a cast the page of a title shows.
const castLimit = 20;

/// Most that is asked for of a list of names, such as all albums. At 700 bytes each, that is all anyone waits for.
const longListLimit = 20000;

/// Most entries in one place of a car. Google asks for few, and cars cut longer lists off without a word, as they do
/// with those of more than 256 KB. So no name may be longer than this either.
const mediaListLimit = 200;
const mediaTextLimit = 80;

/// Of each kind of favourites, so that all four fit in one place.
const mediaFavoriteLimit = 49;

/// What there is to go on with, by kind, and how many of the songs heard last tell which albums they were from.
const mediaRecentLimit = 20;
const mediaBegunLimit = 10;
const mediaHeardLimit = 100;

/// How many of the songs heard last have to be from the same album before that counts as heard.
const mediaAlbumShare = 2;

/// Of each kind when someone asks by voice, and how many artists of nearly the same name are looked through.
const mediaSearchLimit = 40;
const mediaArtistLimit = 10;

/// How long a list for a car may take. After ten seconds without one, Google calls an app broken.
const mediaAnswerLimit = Duration(seconds: 8);

/// How long other things wait there for the channels, which come with all that is on now. A search can wait twice.
const mediaChannelWait = Duration(seconds: 3);

/// How long the names of all albums and the like are good, and how soon to ask again for what was heard last.
const mediaListLife = Duration(minutes: 5);
const mediaRecentsRest = Duration(seconds: 30);

/// How often the place in what plays is written down, for the case that the device ends the app.
const mediaPlaceInterval = Duration(seconds: 30);

/// How often to write down what a server has been told by then, for the same case.
const toldInterval = Duration(seconds: 5);

/// How many bytes always stay free on a device that things are taken along on. Below that, phones begin to complain.
const roomToKeep = 1000 * 1000 * 1000;

/// After how much of a file to look at the room again, which others may have taken meanwhile. A phone can need longer to say
/// how much there is than to write a block down.
const roomCheckBytes = 32 * 1024 * 1024;

/// What the name of a file ends in as long as it is not whole.
const unfinishedEnding = '.part';

/// How much of a file is held before it is written down. That much is lost when the app is ended.
const fetchBlockBytes = 1024 * 1024;

/// How long a server may say nothing at all before a file counts as broken off. The first word takes longer, because
/// some subtitles have to be taken out of a long film first.
const fetchSilenceLimit = Duration(seconds: 30);
const fetchAnswerLimit = Duration(minutes: 3);

/// How much of a file a system loads at once. So much is lost when somebody has it wait or the server moves, and it has to
/// be on the device twice for a moment.
const systemLoadBytes = 64 * 1024 * 1024;

/// How many of these a system is given ahead, for as long as the app sleeps. It gets slow with thousands.
const systemLoadLimit = 100;

/// How often to look whether the server has made more of a video whose length it does not know. A new piece takes it a
/// tenth of that.
const growingListPause = Duration(seconds: 1);

/// How often to say how much of a file is there.
const fetchReportInterval = Duration(milliseconds: 500);

/// Over how long the speed of a file is taken, and how long it has to have come before anybody is told of it.
const fetchPaceSpan = Duration(seconds: 20);
const fetchPaceLeast = Duration(seconds: 3);

/// How long to wait before a file is tried again: twice as long each time.
const fetchFirstPause = Duration(seconds: 30);
const fetchLongestPause = Duration(hours: 1);

/// How much of a video has to be there already in the first piece after a break, to find the place to go on from: of the
/// pictures and of the sound. The first bits of sound that a server converts are silent.
const pictureOverlap = Duration(seconds: 1);
const soundOverlap = Duration(milliseconds: 250);

/// How far two times of a video can be apart that were the same before they were counted in other units.
const timeRounding = Duration(milliseconds: 2);

/// Sound alone that is no longer than this begins anew after a break. A server goes on with it up to a tenth of a second
/// beside the right place, which is heard in a song, and it makes all of one within seconds.
const longestSong = Duration(minutes: 20);

/// So many pictures in a row that have as many bytes as others are the same ones.
const alikePictures = 8;

/// Jellyfin does not begin to convert closer to the end than this. When it is told to, it begins earlier and leaves out
/// what comes last.
const conversionTail = Duration(seconds: 6);

/// How much of a video may be missing at its end that is not worth asking for. No picture is as short.
const unseenEnd = Duration(milliseconds: 20);

/// The server ends a conversion that nobody has asked about for a minute, also while it still sends a piece of it.
const conversionPingInterval = Duration(seconds: 30);

/// Once a day it throws away by itself what nobody has told it about.
const conversionKeptFor = Duration(days: 1);

/// How many pieces are looked at after a break before that is given up for now. Each time it goes back twice as far.
const pieceSearchLimit = 12;

/// The most bits a second that a server is asked for when it makes a copy of a title. No film has as many, so none is
/// converted for having too many.
const copyBitrate = 1000 * 1000 * 1000;

/// The same for the sound of a song, which nobody tells from the original. Without a word a server takes 128,000.
const copiedSongBitrate = 320 * 1000;

/// How many bits a server spends at most on each point of a picture that it converts, as a guess: it looks for a good
/// picture and stops there. With AV1 it takes all the bits that it may.
const convertedBitsPerPixel = {'h264': 0.1, 'hevc': 0.04};

/// Two pictures are as large as each other when one has so much of the other's lines. Servers round what they make to
/// whole blocks.
const sameSizeShare = 0.95;

/// Nobody needs to hear of a video that has up to so much of the bitrate it was to have. Servers only aim at that: a film of
/// 40 seconds in AV1 had a tenth more.
const mostExcess = 1.25;

/// How long somebody waits to hear what a server would make of a title.
const forecastLimit = Duration(seconds: 6);

/// How many questions about copies are open at the same time.
const copiesAskedAtOnce = 4;

/// Of more videos than that nobody hears what comes of a quality before they choose it. Each is two questions, and with
/// every change to a quality of their own they would all be asked again.
const mostForetold = 50;

/// How wide the pictures are that come along with a title: behind its page, on it, on the card of a chapter, and at most
/// while seeking.
const keptBackdropWidth = 1280;
const keptPictureWidth = 640;
const keptCardWidth = 400;
const keptPreviewWidth = 400;

/// When the server takes something for watched, and up to where it does not count as begun. An audiobook has the same
/// time at both ends instead, and what is shorter than [shortestWithPlace] is either begun or watched.
const watchedFrom = 0.05;
const watchedTo = 0.9;
const shortestWithPlace = Duration(minutes: 5);
const heardBookMargin = Duration(minutes: 5);

/// How many episodes someone has who always wants the next ones.
const nextEpisodeCount = 3;

/// How long to wait for the server before a title that is on this device does without it, and how often to look whether
/// it is back.
const hereWait = Duration(seconds: 1);
const hereLookInterval = Duration(seconds: 5);

/// How long it has to say that it is there after a question to it has failed. That is more, because a server in trouble is
/// slow, and once it has counted as away everything loads again.
const hereDoubt = Duration(seconds: 4);

/// How often a device looks for a new version of the app: once a day, also when the television goes on a little earlier
/// than the evening before.
const versionLookInterval = Duration(hours: 20);

/// How long whoever wanted nothing of a new version hears nothing more of it.
const versionSilence = Duration(days: 7);

/// How long after somebody went off to allow it the app still goes on by itself.
const permitLimit = Duration(minutes: 10);

/// How long the system may take to ask and to install before it is taken for a no.
const installAnswerLimit = Duration(minutes: 5);

/// How many times the size of a new version has to be free: for the file, for what the system copies of it, and for the
/// app that comes of it.
const installRoomShare = 3;

/// More than that about a new version nobody reads on a TV.
const newsLimit = 280;
