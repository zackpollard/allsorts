#!/usr/bin/env python3
"""Tries out the app on an iPad or iPhone by itself, in less than twenty minutes, and says how it went.

  measure_ios.py <folder for what it finds> <folder with server.json>...
      --start "<command>"   starts the app anew on the device, and --front "<command>" brings it back to the front. Without --front
                            whatever needs it is left out. With install_ios.sh on a Mac these are
                              ssh <Mac> xcrun devicectl device process launch --timeout 45 --terminate-existing --device <device> <name of the app> -- -apart
                              ssh <Mac> xcrun devicectl device process launch --timeout 45 --device <device> <name of the app> -- -apart
                            devicectl takes the word for options of its own when "--" is not before it. Both have to give up by
                            themselves within a minute, because what this starts on the Mac goes on there when this has long ended
      --library <folder>    another test server, with a library that is too long to be fetched at once
      --only films,music    only these parts

  start      the app from nothing to its first page, three times
  pages      a library, a film, the search and the guide, until each is there
  scrolling  a finger that throws the home page, a long library and the guide: how many pictures a second, and how late the latest came
  films      one of each kind of video, as a file and as something that the server has to wrap anew or convert
  jumps      forth and back in a film, and in a long one
  subtitles  one film of each kind of them
  live       a channel, and a recording that is still running: from its beginning, on, and to live
  music      an album while the app is out of sight
  away       leaving the app in the middle of a film, and coming back

It needs a build that listens to this PC, DEV_BRIDGE=http://<this PC>:<port> tool/build_ios.sh, and BRIDGE_PORT=<port> here. Such a
build makes no sound and leaves alone what other apps play, and this looks for that before it plays anything. The volume and the
settings of the device stay as they are.
Whoever uses the app on that device keeps everything they have there. "-apart" gives the app a place of its own for as long as it runs,
as if it was just installed, and only in there does this sign in anywhere. Whoever opens the app after that finds what they left.
It waits until somebody has opened the app and put the device down, and begins once nobody has touched it for a while and nothing plays,
is read or is typed there. It stops when somebody touches the screen or a key in the app, or when that goes out of sight: the app
closes at once, nothing else is done with the device, and then this tidies up on the test server. In the end the app is closed too.
While the search shows the keyboard of the system, only letters count there, and a touch above it.
So tell whoever has the device before you start this. Out of sight, which is at each start and for up to a
minute with "music" and with "away", the app does not see what they do, and comes back in front of it.
Everything it finds goes into the folder: table.md, numbers.jsonl, and pictures of the pages of the app, which it draws itself. In those
a video is a hole. All servers are test servers, as for tour.py. The first one needs channels and music. The device has to reach them at
the address of this PC.
"""
import argparse, contextlib, json, pathlib, signal, statistics, subprocess, sys, threading, time

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import bridge, measure_android, tour
from measure_android import InUse, describe_video, draw_table, read_film

# How many minutes each may take. What one leaves over goes to those after it.
PARTS = {"start": 1.5, "pages": 3, "scrolling": 2, "films": 5.5, "jumps": 1.5, "subtitles": 1, "live": 2.5, "music": 1.5, "away": 1}
START_TIMES = 3
PAGE_TIMES = 2
THROWS = 3
SETTLE_SECONDS = 2
WATCH_SECONDS = 4
# Two of the shortest songs.
HIDDEN_SECONDS = 50
# iOS lets the app run on for ten seconds.
AWAY_SECONDS = 15
# Nobody waits for the app for longer than this.
WAIT_SECONDS = 3600
# Whoever opened the app has put the device down by then.
STILL_SECONDS = 20
# For longer than anything takes here, and not for long after the last word from this PC.
AWAKE_SECONDS = 120
LOOK_SECONDS = 0.3
COMMAND_SECONDS = 60
GONE = ("inactive", "hidden", "paused", "detached")
# AVPlayer opens these by itself, when the video in them goes by a name that it knows.
FILES = ("mp4", "m4v", "mov")
NAMES = (None, "", "avc1", "hvc1", "dvh1", "av01")
# In the order in which they matter on a screen with HDR.
KINDS = (
    ("h264", "SDR"), ("hevc", "HDR10"), ("hevc", "DOVI"), ("hevc", "DOVIWithHDR10"), ("hevc", "DOVIWithHLG"), ("hevc", "HLG"),
    ("hevc", "SDR"), ("hevc", "HDR10Plus"), ("av1", "HDR10"), ("vc1", "SDR"),
)
JUMPS = {"a film": (120, 20, 170, 60), "a long film": (3000, 5000, 60)}
SUBTITLES = ("subrip", "ass", "PGSSUB")
UP, DOWN = "50 80 50 20 120", "50 20 50 80 120"


def is_file(film):
    return film["MediaSources"][0].get("Container", "").split(",")[0] in FILES


def choose_films(films):
    """For each kind one that is a file for the device and one that is not, those with the most data. In the order of KINDS."""
    chosen = {}
    for film in films:
        video, _ = read_film(film)
        kind = video and (video["Codec"], video.get("VideoRangeType"))
        if kind not in KINDS or is_file(film) and video.get("CodecTag") not in NAMES:
            continue
        place = (KINDS.index(kind), not is_file(film))
        if place not in chosen or (video.get("BitRate") or 0) > (chosen[place][1].get("BitRate") or 0):
            chosen[place] = (film, video)
    return [chosen[place] for place in sorted(chosen)]


def find_subtitles(films):
    """The first film with each kind of them, and the number that they have there."""
    found = {}
    for film in films:
        for stream in film["MediaSources"][0]["MediaStreams"]:
            if stream["Type"] == "Subtitle" and stream.get("Codec") in SUBTITLES:
                found.setdefault(stream["Codec"], (film, stream["Index"]))
    return found


def sum_up_throws(throws):
    """Of several with a finger, the usual one, and the worst that happened in any."""
    moved = [throw for throw in throws if "gap50" in throw]
    if not moved:
        return {"pictures a second": "it did not move"}
    return {
        "pictures a second": round(statistics.median(1000 / float(throw["gap50"]) for throw in moved)),
        "one of a hundred came after, ms": max(float(throw["gap99"]) for throw in moved),
        "left out": sum(throw["dropped"] for throw in moved), "of": sum(throw["frames"] for throw in moved),
        "to build 95 of 100, ms": max(float(throw["build95"]) for throw in moved),
        "to draw them, ms": max(float(throw["raster95"]) for throw in moved),
    }


class Hands:
    """Notices when somebody uses the device, and ends the round then, wherever it is."""

    def __init__(self, close):
        self.close = close
        # Why the round has to end. Nothing takes that back.
        self.reason = None
        self.noticed, self.is_expected, self.is_finishing, self.is_over = None, False, False, threading.Event()

    def ask(self):
        return json.loads(bridge.ask("used", ""))

    def look(self):
        try:
            return self.judge(self.ask())
        except Exception as error:
            return f"The bridge no longer says whether somebody uses the device ({error})"

    def judge(self, news):
        """Being out of sight is only a reason when this did not send it there."""
        for what in news:
            if what in GONE and not self.is_expected:
                return "The app went out of sight"
            if what not in GONE and what != "resumed":
                return f"Somebody {what}"

    def watch(self):
        while not self.is_over.wait(LOOK_SECONDS):
            if reason := self.look():
                self.noticed = reason
                return signal.pthread_kill(threading.main_thread().ident, signal.SIGUSR1)

    def interrupt(self, *_):
        if not self.reason and not self.is_over.is_set():
            self.end(self.noticed)

    def end(self, reason):
        """The app closes first. Whatever is still to be done elsewhere comes after that."""
        self.reason = reason
        self.close()
        if not self.is_finishing:
            self.check()

    def check(self):
        """An error on the way out may have taken the place of the first InUse, so everything that uses the device asks here."""
        if self.reason:
            raise InUse(self.reason)

    @contextlib.contextmanager
    def finishing(self):
        """What is in here goes on to its end, although the app closes. Then the round ends, also when it failed."""
        self.is_finishing = True
        try:
            yield
        finally:
            self.is_finishing = False
            self.check()

    @contextlib.contextmanager
    def watching(self):
        before = signal.signal(signal.SIGUSR1, self.interrupt)
        watcher = threading.Thread(target=self.watch)
        watcher.start()
        try:
            yield
        finally:
            self.is_over.set()
            watcher.join()
            signal.signal(signal.SIGUSR1, before)

    @contextlib.contextmanager
    def away(self):
        """What happens in here takes the app out of sight."""
        self.is_expected = True
        try:
            yield
        finally:
            # The news of that may still be on its way.
            time.sleep(2 * LOOK_SECONDS)
            self.is_expected = False


class App(tour.App):
    """Hears nothing more of the round once somebody wants the device, except that it has to close."""

    def __init__(self, hands):
        self.hands = hands

    def do(self, name, value=""):
        self.hands.check()
        return super().do(name, value)

    def close(self):
        """By itself, as no Mac may be there any more. One that is out of sight for long hears nothing, and ends when it is opened
        again. One that somebody opened for themselves stays open."""
        # The round ends whether it was heard or not.
        with contextlib.suppress(Exception):
            if super().do("device").get("isApart"):
                super().do("leave", "apart")


class Round(measure_android.Evening):
    minutes = PARTS

    def __init__(self, folder, servers, library, commands, parts):
        super().__init__(None, folder, [*servers, *filter(None, [library])], PAGE_TIMES, parts)
        self.about = ["A device that never said what it is"]
        self.commands, self.hands, self.notes = commands, Hands(lambda: self.app.close()), tour.Notes()
        self.app = App(self.hands)
        self.library = len(self.servers) - 1
        self.film_servers = range(len(servers))
        # What the device said of itself in the beginning, and most lately.
        self.first, self.last = {}, {}
        self.throws, self.jumps_seen, self.subtitles_seen, self.warmth = [], [], [], []

    # The device and the app

    def wait_for_app(self):
        """Until somebody has opened it and put the device down."""
        self.say("Waiting for the app")
        end, still = time.monotonic() + WAIT_SECONDS, 0
        while not tour.is_there():
            if time.monotonic() > end:
                raise RuntimeError("the app did not come")
        self.say(f"It is there. This begins once nobody has touched it for {STILL_SECONDS} s")
        while still < STILL_SECONDS:
            if time.monotonic() > end:
                raise RuntimeError("nobody put the device down with the app in front")
            time.sleep(1)
            still = still + 1 if self.is_left_alone() else 0

    def is_left_alone(self):
        """Changes nothing in there, because it may still be somebody's."""
        try:
            self.check_build()
            now = self.app.do("info")
            return not self.hands.ask() and now["state"] == "resumed" and now.get("isBusy") is False
        except (OSError, RuntimeError):
            # It is still opening, or somebody has closed it again.
            return False

    def check_build(self):
        """Returns what the device says about itself."""
        facts = self.app.do("device")
        if facts.get("isSilent") is not True:
            sys.exit("This build could be heard, so it is left alone. Builds with DEV_BRIDGE make no sound on iPhones and iPads.")
        if "isApart" not in facts:
            sys.exit("This build is too old to leave alone whoever is signed in there. Put a new one on the device.")
        return facts

    def go_apart(self):
        """Out of what belongs to whoever uses the app, before anything is done with it."""
        self.first = self.check_build()
        self.about = [
            f"{self.first['kind']}, {self.first['system']}, {self.first['screenRate']} pictures a second",
            f"HDR goes up to {self.first.get('mostHeadroom', 0):.1f} times the light of white",
            f"battery {self.first['battery']} %{', saves power' if self.first['savesPower'] else ''}",
        ]
        self.note("device", self.first)
        if not self.first["isApart"]:
            self.check_command("start")
            with self.hands.away():
                self.order("start")
                self.app.do("opening")
        self.check_here()

    def check_here(self):
        try:
            is_apart = self.app.do("device")["isApart"]
        except OSError as error:
            # It closes at a touch, and the news of that may have been lost.
            self.hands.end(f"The app no longer answers ({error})")
        if not is_apart:
            self.hands.end("The app was opened without -apart, so somebody may be using it")
        self.app.do("awake", str(AWAKE_SECONDS))
        if (state := self.app.do("info")["state"]) != "resumed":
            self.hands.end(f"The app is {state}")

    def enter(self, index):
        self.check_here()
        folder, server = self.servers[index]
        if self.wait_until(lambda now: "server" in now).get("server") != server.id:
            answer = json.loads(bridge.signin(folder))
            if "error" in answer:
                raise RuntimeError(f"could not sign in on {server.state['url']}: {answer['error']}")
            if self.wait_until(lambda now: now.get("server") == server.id).get("server") != server.id:
                raise RuntimeError(f"the app did not get to {server.state['url']}")
        self.tour = tour.Tour(server, self.app, self.times, None)
        self.tour.notes = self.notes
        self.tour.check()

    def check_command(self, name):
        if not self.commands.get(name):
            raise RuntimeError(f"needs --{name}")

    def order(self, name):
        """Has the Mac do something with the app. It would go on there without this, and open the app again behind the back of
        somebody who touches it meanwhile. So this waits for it, and closes that one as well. Whatever is over ssh cannot be called back,
        and has to give up by itself before this does."""
        self.hands.check()
        with self.hands.finishing():
            try:
                done = subprocess.run(self.commands[name], shell=True, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=COMMAND_SECONDS)
            finally:
                if self.hands.reason:
                    self.app.close()
        if done.returncode:
            raise RuntimeError(f"--{name}: {(done.stderr or done.stdout).strip()[-300:]}")

    @contextlib.contextmanager
    def hidden(self):
        """The app is out of sight in here, and in front again after that."""
        self.check_command("front")
        with self.hands.away():
            self.app.do("hide")
            if self.wait_until(lambda now: now["state"] in ("hidden", "paused"))["state"] == "resumed":
                raise RuntimeError("the app stayed in sight")
            try:
                yield
            finally:
                self.order("front")
                self.wait_until(lambda now: now["state"] == "resumed")

    def feel(self, part):
        """How warm it is after a part, and how much memory the app has."""
        facts = self.last = self.app.do("device")
        self.warmth.append({
            "after": part, "heat": facts["heat"], "battery, %": facts["battery"], "memory, MB": facts["memoryMb"],
            "left for the app, MB": facts["memoryLeftMb"], "pictures kept, MB": self.app.do("info")["keptPicturesMb"],
        })

    @contextlib.contextmanager
    def finishing(self):
        with self.hands.finishing():
            try:
                yield
            except OSError as error:
                # Otherwise that goes unsaid, as the touch is why this ends.
                if self.hands.reason:
                    self.wrong.append(f"something may be left on the test server: {error}")
                raise

    def attempt(self, what, do):
        done = super().attempt(what, do)
        self.hands.check()
        if what in PARTS:
            super().attempt(f"the heat after {what}", lambda: self.feel(what))
        return done

    def shoot(self, name):
        self.app.do("shot", name)

    def open(self, number):
        self.app.do("go", "home")
        self.app.rest()
        self.app.do("open", number)
        return self.app.rest()

    # What it tries

    def start(self):
        self.check_command("start")
        self.enter(0)
        for _ in range(START_TIMES):
            self.check_here()
            last = self.app.do("opening")["process id"]
            with self.hands.away():
                self.app.do("leave")
                time.sleep(1)
                self.order("start")
                opening = self.app.do("opening")
            if opening["process id"] == last:
                raise RuntimeError("the app was not closed")
            self.notes.add("open the app", opening, tour.OPENING)
        self.shoot("home")

    def pages(self):
        self.enter(0)
        for part in (tour.Tour.library, tour.Tour.search, tour.Tour.guide):
            self.check_here()
            self.attempt(f"the page: {part.__name__}", lambda: part(self.tour))
            self.shoot(part.__name__)

    def scrolling(self):
        self.enter(0)
        self.throw("home", lambda: self.tour.go_home())
        self.throw("the guide", lambda: self.open(self.tour.live["Id"]))
        self.enter(self.library)
        films = self.tour.films
        self.throw(f"a library with {self.tour.count_films(films)} films", lambda: self.open(films["Id"]))

    def throw(self, where, go):
        self.check_here()
        go()
        throws = []
        for way in (UP,) * THROWS + (DOWN,) * THROWS:
            self.app.do("drag", way)
            self.app.rest()
            throws.append(self.app.do("frames"))
        self.throws.append({"where": where, **sum_up_throws(throws)})
        self.note("throws", {"where": where, "throws": throws})

    def films(self):
        seen = set()
        for index in self.film_servers:
            self.enter(index)
            films = self.server.ask(
                "/Items", userId=self.tour.person, includeItemTypes="Movie,Episode,Video", recursive="true", sortBy="SortName", fields="MediaSources", limit=1000,
            )["Items"]
            chosen = [(film, video) for film, video in choose_films(films) if (describe_video(video), is_file(film)) not in seen]
            for film, video in self.in_time(f"films of {self.server.state['url']}", chosen):
                seen.add((describe_video(video), is_file(film)))
                about = f"{film['Name']}: {describe_video(video)}"
                self.say(about)
                self.attempt(about, lambda: self.watch(film, video))

    def watch(self, film, video):
        with self.playing(film) as answer:
            time.sleep(SETTLE_SECONDS)
            began = self.app.do("picture")
            time.sleep(WATCH_SECONDS)
            now, device = self.app.do("picture"), self.app.do("device")
            found = {
                "film": film["Name"], "video": describe_video(video), "came as": "a file" if is_file(film) else film["MediaSources"][0]["Container"],
                "played": now.get("method"), "tap to picture, ms": round(answer.get("moving") or 0) or None,
                "until the server had answered": round(answer.get("answered") or 0) or None,
                "shown as": f"{now['range']}{', in ordinary colours' if now['isConverted'] else ''}" if now.get("range") else None,
                "light above white": f"{device.get('headroom', 0):.1f}", "decoder": now["decoder"], "left out": now["dropped"],
                f"moved in {WATCH_SECONDS} s": round((now["position"] - began["position"]) / 1000, 1),
            }
        self.films_seen.append(found)
        self.note("film", {**found, "device": device, "answer": answer})

    def list_films(self):
        return self.tour.list_films(self.tour.films, fields="MediaSources", limit=200)["Items"]

    def jumps(self):
        self.enter(0)
        films = sorted((film for film in self.list_films() if read_film(film)[0]), key=lambda film: film["RunTimeTicks"])
        usual = next(film for film in films if film["RunTimeTicks"] >= (max(JUMPS["a film"]) + 5) * 10**7)
        for what, film in (("a film", usual), ("a long film", films[-1])):
            if film["RunTimeTicks"] < max(JUMPS[what]) * 10**7:
                raise RuntimeError(f"needs {what} on the first server")
            with self.playing(film):
                time.sleep(SETTLE_SECONDS)
                for second in JUMPS[what]:
                    self.jumps_seen.append({"in": f"{what}, {film['Name']}", **self.jump(str(second))})
        self.note("jumps", {"seen": self.jumps_seen})

    def jump(self, to):
        now = self.app.do("jump", to)
        time.sleep(1)
        after = self.app.do("info")
        return {
            "to, s": to, "took, ms": now["tookMs"], "at, s": round(now["position"] / 1000, 1), "then": after.get("phase"),
            "a second later, s": round((after.get("position") or 0) / 1000, 1),
        }

    def subtitles(self):
        self.enter(0)
        for kind, (film, index) in find_subtitles(self.list_films()).items():
            self.attempt(f"subtitles, {kind}", lambda: self.read(kind, film, index))

    def read(self, kind, film, index):
        with self.playing(film):
            self.app.do("subtitle", str(index))
            time.sleep(SETTLE_SECONDS)
            self.shoot(f"subtitles-{kind}")
            self.subtitles_seen.append({"kind": kind, "film": film["Name"], "chosen": self.app.do("info").get("subtitle") == index, "picture": f"subtitles-{kind}.png"})

    def live(self):
        self.enter(0)
        channels = self.server.ask("/LiveTv/Channels", userId=self.tour.person)["Items"]
        if not channels:
            raise RuntimeError("the first server has no channels")
        with self.recording() as find_recording:
            channel = next(channel for channel in channels if channel.get("Number") == "1")
            self.attempt("a channel", lambda: self.watch_channel(channel, "1080p"))
            self.attempt("a recording that is still running", lambda: self.watch_recording(find_recording()))

    def watch_channel(self, channel, kind):
        with self.tuned(channel["Id"]) as answer:
            time.sleep(WATCH_SECONDS)
            facts = self.app.do("picture")
            self.channels_seen.append({
                "channel": f"{channel['Number']} {channel['Name']}", "played": facts.get("method"), "decoder": facts["decoder"],
                "tap to picture, ms": round(answer.get("moving") or 0) or None, "stands still": facts.get("isStalled"),
            })
            self.shoot("channel")
            self.jumps_seen.extend({"in": "a channel", **self.jump(to)} for to in ("0", "live"))

    def watch_recording(self, recording):
        with self.tuned(recording) as answer:
            now = self.app.do("info")
            self.recording_seen = [{"": "opened", "tap to picture, ms": round(answer.get("moving") or 0) or None, "then": now.get("phase"), "at, s": round(now["position"] / 1000, 1)}]
            time.sleep(SETTLE_SECONDS)
            self.jumps_seen.extend({"in": "a recording that is still running", **self.jump(to)} for to in ("5", "live", "0", "live"))

    def music(self):
        self.enter(0)
        albums = self.server.ask("/Items", userId=self.tour.person, includeItemTypes="MusicAlbum", recursive="true")["Items"]
        songs = {album["Id"]: self.server.ask("/Items", userId=self.tour.person, parentId=album["Id"], sortBy="IndexNumber")["Items"] for album in albums}
        # The one that gets furthest in the time.
        album = min((album for album in albums if len(songs[album["Id"]]) > 2), key=lambda album: sum(song["RunTimeTicks"] for song in songs[album["Id"]][:2]))
        self.say(f"{album['Name']}, out of sight for {HIDDEN_SECONDS} s")
        self.check_here()
        self.open(album["Id"])
        try:
            self.app.do("key", "select")
            self.wait_for_picture()
            self.shoot("album")
            with self.hidden():
                self.music_seen = self.listen()
            now = self.app.do("info")
            self.music_seen.append(f"In front again: {now.get('phase') or 'nothing plays'}.")
        finally:
            self.stop()
        self.note("music", {"seen": self.music_seen})

    def listen(self):
        began, seen = time.monotonic(), []
        while (passed := time.monotonic() - began) < HIDDEN_SECONDS:
            try:
                now = self.app.do("info")
            except OSError:
                return [f"After {passed:.0f} s nothing was heard of the app any more. A build that makes no sound may be stopped sooner than one that is heard."]
            if now.get("playing") and now["playing"] not in seen:
                seen.append(now["playing"])
            time.sleep(WATCH_SECONDS)
        return [f"After {passed:.0f} s out of sight it was {now.get('phase') or 'silent'}, in song {len(seen)}, {(now.get('position') or 0) / 1000:.0f} s from its beginning."]

    def away(self):
        self.enter(0)
        film = max((film for film in self.list_films() if read_film(film)[0]), key=lambda film: film["RunTimeTicks"])
        with self.playing(film):
            # The server keeps no place at the beginning of a film.
            self.app.do("jump", str(film["RunTimeTicks"] // (2 * 10**7)))
            time.sleep(SETTLE_SECONDS)
            before = self.app.do("info")
            with self.hidden():
                time.sleep(AWAY_SECONDS)
                place = self.server.ask(f"/Items/{film['Id']}", userId=self.tour.person)["UserData"]["PlaybackPositionTicks"] / 10**7
                watching = any((session.get("NowPlayingItem") or {}).get("Id") == film["Id"] for session in self.server.ask("/Sessions"))
            now = self.app.do("info")
            self.app.do("key", "play")
            time.sleep(SETTLE_SECONDS)
            after = self.app.do("info")
            self.away_seen.append({
                "left at, s": round(before["position"] / 1000, 1), "place on the server, s": round(place, 1), "the server still shows it as playing": watching,
                "back again": now.get("phase"), "at, s": round((now.get("position") or 0) / 1000, 1), "after Play": after.get("phase"), "then at, s": round((after.get("position") or 0) / 1000, 1),
            })
        self.note("away", {"seen": self.away_seen})

    # What it says

    def list_tables(self):
        if self.last:
            yield (
                "Was the device left as it was?",
                f"- Its volume: {self.first['volume']:.2f} before, {self.last['volume']:.2f} after",
                f"- Another app played: {'yes' if self.first['othersPlay'] else 'no'} before, {'yes' if self.last['othersPlay'] else 'no'} after",
            )
        if self.notes.times:
            yield "Until it was on the screen", "Milliseconds. `tour.py` says what the words mean.", "", *draw_table(list(self.pivot()))
        if self.throws:
            yield "Thrown with a finger", "", *draw_table(self.throws)
        if self.films_seen:
            yield "Films", "", *draw_table(self.films_seen)
        if self.jumps_seen:
            yield "Jumps", "", *draw_table(self.jumps_seen)
        if self.subtitles_seen:
            yield "Subtitles", "", *draw_table(self.subtitles_seen)
        if self.channels_seen:
            yield "A channel", "", *draw_table(self.channels_seen)
        if self.recording_seen:
            yield "A recording that is still running", "", *draw_table(self.recording_seen)
        if self.away_seen:
            yield "Left in the middle of a film", "", *draw_table(self.away_seen)
        if self.music_seen:
            yield "Music out of sight", *(f"- {line}" for line in self.music_seen)
        if self.warmth:
            yield "Heat and memory", "", *draw_table(self.warmth)

    def pivot(self):
        """A line for each thing that was done, with the middle of each moment and the worst behind it."""
        moments = ("first", "page", "content", "cards", "picture", "slowest")
        rows = {}
        for row in self.notes.rows():
            if row["moment"] in moments:
                rows.setdefault(row["what"], {})[row["moment"]] = f"{row['middle']:.0f} ({row['worst']:.0f})"
        for what, found in rows.items():
            yield {"": what, **{moment: found.get(moment) for moment in moments}}

    def ask_people(self):
        yield "Films in HDR: are they as bright as in the app of a streaming service, and are skin and sky the right colours, beside those without?"
        yield "With the app that everybody gets, which can be heard: do lips and voices go together, also with AirPods?"
        yield "Does scrolling feel like that of other apps, and is anything too small, too large or hard to hit?"
        yield "The buttons on the lock screen, a call or an alarm in the middle of a film, and AirPods that go back into their case. All of it takes the app that can be heard."
        yield "Was it warm in the hand after the films?"


def run(options):
    options.folder.mkdir(parents=True, exist_ok=True)
    parts = [part for part in PARTS if not options.only or part in options.only]
    listening = bridge.listen(bridge.FIRST, options.folder)
    try:
        time.sleep(1)
        trial = Round(options.folder, options.servers, options.library, {"start": options.start, "front": options.front}, parts)
        try:
            trial.wait_for_app()
            with trial.hands.watching():
                trial.go_apart()
                trial.go_through()
            trial.say("Done")
        except BaseException as error:
            trial.broken_off = trial.hands.reason or str(error) or type(error).__name__
            if not trial.hands.reason:
                raise
            sys.exit(f"{trial.hands.reason}. So this ends here.")
        finally:
            if not trial.hands.reason:
                trial.app.close()
            table = trial.sum_up()
            (options.folder / "table.md").write_text(table)
            print("", table, sep="\n")
    finally:
        listening.terminate()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=pathlib.Path)
    parser.add_argument("servers", type=pathlib.Path, nargs="+")
    parser.add_argument("--start")
    parser.add_argument("--front")
    parser.add_argument("--library", type=pathlib.Path)
    parser.add_argument("--only", type=lambda text: set(text.split(",")))
    options = parser.parse_args()
    if unknown := (options.only or set()) - set(PARTS):
        parser.error(f"There is no part {', '.join(sorted(unknown))}")
    run(options)


if __name__ == "__main__":
    main()
