#!/usr/bin/env python3
"""Tries out the app on an Android device by itself, in twenty to thirty minutes, and says how it went.

  measure_android.py run <address> <folder for what it finds> <folder with server.json>...
      --package <file>    installs this first. It has to be a build that listens to this PC:
                          DEV_BRIDGE=http://127.0.0.1:8787 tool/build_android.sh
                          With another port there, this needs BRIDGE_PORT=<port>
      --only look,films   only these parts: look live films next drawing away music
      --times 2           how often it goes through the ways of drawing, there and back
      --aloud             leaves the volume alone. Otherwise nothing is heard
  measure_android.py keys <address> <folder> [--package <file>]
                          tells what becomes of each key that somebody presses on the remote. One that the app has no
                          name for has a number there: 0x11, and then the one of Android in eight digits
  measure_android.py numbers <address> <file>      writes one more line, as android.sh numbers does

  look      what the device says about itself: its screen, HDR, decoders, and where sound can go and in which formats.
            A receiver only counts while it is on. Also whether Flutter draws with Vulkan or with OpenGL
  live      a channel of each kind that tool/test_server/live_tv.py sends, among them those whose pictures come in halves, and
            a recording that is still running: from its beginning, on, and to live
  films     one film of each kind of video and of sound that the servers have. In between it says what is on, for whoever
            looks and listens
  next      from one film to another in a playlist, five times, with those in 4K and Dolby Vision that the device played itself
  drawing   Flutter as a surface and as a texture, with Impeller and without: the start, rows, a library, a film, and the
            controls over a moving film. Whichever leaves out the fewest pictures is the one for MainActivity.kt
  away      Home during a film, and coming back, also after Android has ended the app
  music     twenty minutes of it, and whether the device leaves it on the screen. Only when asked for, because nobody may touch
            the device for all that time

Everything it finds goes into the folder: table.md, numbers.jsonl, what the device said, and a picture of every film. What it
has no time for is in the table too, and so is what broke it off. Then it ends with an error.
It only starts when nothing but the start page of the device is on its screen, and stops at once when somebody presses a key
of its remote, or when the way to the device was gone for a moment. Of a key from the remote of a TV that the device is plugged
into (HDMI-CEC), or from a phone, only the app tells. That is asked between two things, so it can take half a minute.
In the end the app is closed, the volume is what it was, and a device that slept goes back to sleep, also when this PC is gone
by then. android.sh <address> remove takes the app off again.
The first server is the one that everything but the films is done with. All of them are test servers, as for tour.py, and a
device in the network has to reach them at the address of this PC.
"""
import argparse, contextlib, ipaddress, itertools, json, os, pathlib, queue, re, signal, statistics, subprocess, sys, threading, time, traceback, urllib.error

sys.dont_write_bytecode = True  # Keeps the source folder clean.
sys.path.append(str(pathlib.Path(__file__).parents[1] / "test_server"))
import bridge, live_tv, tour

TOOL = pathlib.Path(__file__).with_name("android.sh")
APP = os.environ.get("APP", "io.github.zackpollard.allsorts.dev")
WAYS = {"surface": (), "texture": ("texture",), "surface, old": ("old",), "texture, old": ("texture", "old")}
# What the table says of each way of drawing. Everything else is in numbers.jsonl.
SHOWN = (
    ("open the app", "page"), ("open the app", "picture"), ("hold right", "missed"), ("hold right", "slowest"),
    ("hold down in the library", "missed"), ("hold down in the library", "slowest"), ("film", "content"),
)
# None of these pauses the film or moves it on.
CONTROLS = ("down", "right", "right", "right", "left", "left", "up", "down")
# Test films of HDR are hardly longer than these together.
SETTLE_SECONDS = 2
WATCH_SECONDS = 5
BETWEEN_KEYS = 0.8
# Half a second after a change the server tells everybody. Jellyfin 12.4 crashes when somebody leaves at that very moment.
TELL_SECONDS = 1
# A recording that was ended is still written to for a moment.
END_SECONDS = 3
NEXT_TIMES = 5
MUSIC_MINUTES = 20
LOOK_SECONDS = 30
START_SECONDS = 12
AWAY_SECONDS = 10
MOST_WAITED = 30
# Between two of them a picture was left out.
LATE = 1.5
LISTEN_SECONDS = 10
# How soon it is noticed that the way to the device was gone.
WAY_SECONDS = 0.5
# How long a key takes to do what it does, and how long nobody presses one before that is the end.
KEY_SECONDS = 1.5
LAST_KEY_SECONDS = 60
LEAVE_SECONDS = 30


class InUse(Exception):
    """Somebody is using the device, or may be."""


class Device:
    def __init__(self, address):
        self.address = address
        self.used = 0

    def do(self, *words):
        answer = subprocess.run([TOOL, self.address, *words], capture_output=True, text=True, errors="replace", timeout=180)
        if answer.returncode:
            raise RuntimeError(f"{words[0]}: {answer.stderr.strip()}")
        return answer.stdout

    def ask(self, line):
        return self.do("shell", f"{line}; true")

    def open(self, line, *how):
        """Goes on beside everything else, and reads there what is written to it here."""
        serial = f"{self.address}:5555" if self.ip and ":" not in self.address else self.address
        return subprocess.Popen(["adb", "-s", serial, "shell", *how, line], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, errors="replace")

    @property
    def ip(self):
        """Nothing for a device on a cable, and for an emulator."""
        with contextlib.suppress(ValueError):
            return ipaddress.ip_address(self.address.split(":")[0])

    @property
    def host(self):
        """Where its questions come from. Without a way of its own to this PC, that is this PC."""
        return str(self.ip) if self.ip and not self.ip.is_loopback else bridge.THIS_PC

    def find_front(self):
        """The app on its screen, or None while it sleeps or shows a screensaver. What a TV lays over that for a moment, such as
        its volume, belongs to no app."""
        said = self.ask("dumpsys window")
        found = re.search(r"mCurrentFocus=Window\{\S+ u\d+ ([^\s}]+)", said)
        if found and "/" not in found[1]:
            found = re.search(r"mFocusedApp=.* u\d+ ([\w.]+)/", said)
        return found and found[1].split("/")[0]

    def check_free(self):
        home = self.ask("cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME").split("\n")[-2:]
        front = self.find_front()
        if front not in (None, APP) and not any(line.startswith(f"{front}/") for line in home):
            sys.exit(f"{front} is on its screen, so it is left alone.")

    @property
    def wakefulness(self):
        """Awake, Dreaming with a screensaver, Dozing or Asleep."""
        return re.search(r"mWakefulness=(\w+)", self.ask("dumpsys power"))[1]

    def begin(self):
        """Counts pictures from here on. Before Android 10 nothing can be counted."""
        self.ask("dumpsys SurfaceFlinger --timestats -enable -clear")
        self.used = self.read_processor()

    def read_processor(self):
        """In hundredths of a second, over all processors."""
        fields = self.ask(f"cat /proc/$(pidof {APP})/stat").rsplit(") ", 1)[-1].split()
        return int(fields[11]) + int(fields[12]) if len(fields) > 12 else 0

    def read_numbers(self):
        """What came since the last [begin], which begins again."""
        memory = re.search(r"TOTAL(?: PSS:)?\s+(\d+)", self.ask(f"dumpsys meminfo {APP}"))
        used = self.used
        layers = read_layers(self.ask("dumpsys SurfaceFlinger --timestats -dump"))
        self.begin()
        return {
            "at": time.strftime("%H:%M:%S"),
            "memory": memory and int(memory[1]) // 1024,
            "processor": self.used - used,
            "layers": [layer for layer in layers if APP in layer["name"]],
        }


def read_layers(text):
    """How many pictures of each layer were shown, and how many milliseconds lay between two of them."""
    layers = []
    for part in text.split("layerName = ")[1:]:
        found = {name: re.search(rf"^{name} = ([\d.]+)", part, re.M) for name in ("totalFrames", "averageFPS")}
        gaps = re.search(r"present2present histogram is as below:\n(.*)", part)
        layers.append({
            "name": part.split("\n", 1)[0].strip(),
            "pictures": int(found["totalFrames"][1]) if found["totalFrames"] else 0,
            "rate": float(found["averageFPS"][1]) if found["averageFPS"] else 0.0,
            "gaps": {ms: int(count) for ms, count in re.findall(r"(\d+)ms=(\d+)", gaps[1] if gaps else "") if count != "0"},
        })
    return layers


def find_film(layers):
    """While nothing else moves, the film is the layer with the most pictures. Flutter has one with nearly the same name."""
    return max((layer for layer in layers if "SurfaceView" in layer["name"]), key=lambda layer: layer["pictures"], default=None)


def count_late(layer, rate):
    return sum(count for ms, count in layer["gaps"].items() if int(ms) > LATE * 1000 / rate)


def read_decoders(text):
    """One line for each decoder in `dumpsys media.player`, which lists them from Android 10 on."""
    lines = []
    for part in re.split(r"\nMedia type '", text)[1:]:
        kind = part.split("'", 1)[0]
        for decoder in re.split(r"\n  Decoder \"", part)[1:]:
            decoder = decoder.split("\n  Encoder ")[0]
            chip = "the chip" if re.search(r"software-only: 0", decoder) else "the processor"
            levels = re.findall(r"\(([\w.+-]+/[\w.+-]+)\)", decoder.split("colors:")[0])
            size, channels = (re.search(rf'{name} = "([^"]+)"', decoder) for name in ("size-range", "max-channel-count"))
            about = [chip, *(f"up to {size[1].split('-')[-1]}" for _ in range(1) if size), *(f"{channels[1]} channels" for _ in range(1) if channels), " ".join(levels)]
            lines.append(f"{kind}  {decoder.split(chr(34), 1)[0]}  " + ", ".join(filter(None, about)))
    return lines


def read_screen(text):
    """The way the screen is driven right now, all others it knows, and the kinds of HDR it has."""
    modes = {number: f"{width}x{height} at {float(rate):.0f}" for number, width, height, rate in re.findall(r"\{id=(\d+), width=(\d+), height=(\d+), fps=([\d.]+)", text)}
    now = re.search(r"mActiveModeId=(\d+)|\bmodeId (\d+)", text)
    hdr = re.search(r"mSupportedHdrTypes=\[([\d, ]*)\]", text)
    names = {"1": "Dolby Vision", "2": "HDR10", "3": "HLG", "4": "HDR10+"}
    return {
        "mode": now and modes.get(now[1] or now[2]),
        "modes": sorted(set(modes.values())),
        "hdr": [names.get(kind, kind) for kind in re.findall(r"\d+", hdr[1])] if hdr else [],
    }


def read_colours(text):
    """What the layer of the film says its colours are, as `dumpsys SurfaceFlinger` has it: a number, or a name for it."""
    numbers = [int(number, 16) for number in re.findall(r"SurfaceView.*dataspace: (0x[0-9a-f]+)", text)]
    names = " ".join(re.findall(r"dataspace=([^,\n]+)", text))
    curves = {number >> 22 & 31 for number in numbers}
    if 7 in curves or re.search(r"2084|PQ", names):
        return "HDR10"
    if 8 in curves or "HLG" in names:
        return "HLG"
    return "ordinary"


def read_sound(text):
    """What is sent out while something plays: ready sound, or what the receiver has to decode."""
    for output in text.split("Output thread ")[1:]:
        if "Standby: no" in output:
            found = re.search(r"HAL format: \S+ \(AUDIO_FORMAT_(\w+)\)", output)
            devices = re.search(r"Output devices?: \S+ \(AUDIO_DEVICE_OUT_([\w|]+)\)", output)
            return " to ".join(match[1].replace("_", " ") for match in (found, devices) if match)
    return "nothing"


def read_outputs(text):
    """Where sound can go right now, and the formats that each output names by itself, as `dumpsys media.audio_policy` has it."""
    outputs = {}
    for part in text.partition("Available output devices")[2].partition("Available input devices")[0].split("AUDIO_DEVICE_OUT_")[1:]:
        formats = outputs.setdefault(re.match(r"\w+", part)[0].replace("_", " "), {})
        formats |= dict.fromkeys(name.replace("_", " ") for name in re.findall(r"AUDIO_FORMAT_(\w+)", part) if name != "DEFAULT")
    return {name: list(formats) for name, formats in outputs.items()}


def read_drawer(log):
    """What Flutter said last about how it draws."""
    said = re.findall(r"Using the Impeller rendering backend \((\w+)|(opted out of Impeller)", log)
    return " ".join(said[-1]).strip() if said else None


def read_volume(text):
    """How loud films and music are. Nothing while they are muted, or when the device does not say.

    An output that nobody ever made louder or quieter is as loud as the default one, and not in the list."""
    music = re.search(r"^- STREAM_MUSIC:\n((?: .*\n)*)", text, re.M)
    output = music and "Muted: true" not in music[1] and re.search(r"Devices: (\w+)", music[1])
    now = output and (re.search(rf"\({output[1]}\): (\d+)", music[1]) or re.search(r"\(default\): (\d+)", music[1]))
    return int(now[1]) if now else 0


def read_key(line):
    """The name of a key that went down, as `getevent -l` has it. Those that this PC sends are not among them."""
    found = re.search(r"EV_KEY\s+(\w+)\s+DOWN", line)
    return found and found[1]


def is_easy(video, sound):
    return video["Codec"] == "h264" and (sound is None or sound["Codec"] == "aac")


def count_data(found):
    """How much of it is the picture, each second."""
    return found[1].get("BitRate") or 0


def find_rate(stream):
    """The other one counts the halves of a picture from a broadcast or a DVD."""
    return stream.get("AverageFrameRate") or stream.get("RealFrameRate") or 24


def is_4k(stream):
    return (stream.get("Width") or 0) > 1920


def describe_video(stream):
    """What makes one film another kind than the next, for a decoder and for a screen."""
    return " ".join(filter(None, (
        stream.get("Codec"), stream.get("VideoRangeType", "").replace("Unknown", ""),
        f"profile {stream['DvProfile']}" if stream.get("DvProfile") else "", f"{stream.get('BitDepth') or 8} bit",
        "4K" if is_4k(stream) else "",
    )))


def describe_sound(stream):
    return "none" if stream is None else " ".join(filter(None, (stream.get("Codec"), stream.get("Profile"), stream.get("ChannelLayout"))))


def read_film(film):
    """Its video and the sound that plays with it. No video when nobody knows what it is, or when it is too short to watch."""
    streams = (film.get("MediaSources") or [{}])[0].get("MediaStreams", [])
    video = next((stream for stream in streams if stream["Type"] == "Video" and stream.get("Codec")), None)
    sounds = [stream for stream in streams if stream["Type"] == "Audio"]
    is_long = (film.get("RunTimeTicks") or 0) >= (SETTLE_SECONDS + WATCH_SECONDS) * 10**7
    return video if is_long else None, next((stream for stream in sounds if stream.get("IsDefault")), next(iter(sounds), None))


def choose_films(films, seen=()):
    """As few as show every kind of video and of sound once, besides those that were seen."""
    seen, chosen = set(seen), []
    for film in films:
        video, sound = read_film(film)
        kinds = {describe_video(video), describe_sound(sound)} if video else set()
        if not kinds <= seen:
            seen |= kinds
            chosen.append((film, video, sound))
    return chosen


def choose_heavy_films(films):
    """In a row those that a decoder has the most to do with, for as many times Next as there will be."""
    if len(films) < 2:
        raise RuntimeError("needs two films that the device plays as they are")
    films = sorted(films, key=lambda found: ("DOVI" in found[1].get("VideoRangeType", ""), is_4k(found[1]), found[1].get("BitRate") or 0), reverse=True)
    return list(itertools.islice(itertools.cycle(films), NEXT_TIMES + 1))


class Evening:
    def __init__(self, device, folder, servers, times, parts):
        self.device, self.folder, self.times = device, folder, times
        # What is not done yet, or not to its end, and why it never will be.
        self.ahead, self.broken_off = list(parts), None
        self.servers = [(server, tour.Server(server)) for server in servers]
        self.app = tour.App()
        self.tour = None
        self.ways = {}
        self.about, self.channels_seen, self.recording_seen, self.films_seen, self.next_seen, self.away_seen, self.music_seen = [], [], [], [], [], [], []
        # What the device played as it is, by the number of the server.
        self.played = {}
        self.left_out, self.wrong = [], []
        self.until = float("inf")

    def note(self, what, found):
        with (self.folder / "numbers.jsonl").open("a") as file:
            file.write(json.dumps({"what": what, **found}) + "\n")

    def say(self, line):
        print(f"{time.strftime('%H:%M:%S')}  {line}", flush=True)

    def attempt(self, what, do):
        """Whatever goes wrong with one thing, the evening goes on with the next."""
        try:
            return do()
        except InUse:
            raise
        except Exception as error:
            self.say(f"{what} went wrong: {error!r}")
            traceback.print_exc()
            self.wrong.append(f"{what}: {error}")

    @property
    def minutes(self):
        return PARTS

    def go_through(self):
        """Each has its time, so that a long one does not take it from the last."""
        began = time.monotonic()
        while self.ahead:
            part, *later = self.ahead
            self.until = began + 60 * (sum(self.minutes.values()) - sum(self.minutes[name] for name in later))
            self.attempt(part, getattr(self, part))
            self.ahead = later

    def in_time(self, what, things):
        """As many of them as there is time for."""
        for number, thing in enumerate(things):
            if time.monotonic() > self.until:
                self.left_out.append(f"{len(things) - number} of {len(things)} {what}")
                return
            yield thing

    def check_here(self):
        if self.device.find_front() != APP:
            raise InUse("The app is no longer on the screen, and if nobody left it, android.sh log says more")
        if keys := self.app.do("heard")["keys"]:
            raise InUse(f"Somebody pressed {', '.join(keys)}")

    def enter(self, index):
        """Signs in on one of the servers, for everything that comes next. Nothing is pressed on any other."""
        folder, server = self.servers[index]
        if self.device.host == bridge.THIS_PC:
            self.device.do("reverse", server.state["url"].rsplit(":", 1)[1])
        # It answers before anything is on the screen, and then does not say where it is.
        if self.wait_until(lambda now: "server" in now).get("server") != server.id:
            answer = json.loads(bridge.signin(folder))
            if "error" in answer:
                raise RuntimeError(f"could not sign in on {server.state['url']}: {answer['error']}")
            if self.wait_until(lambda now: now.get("server") == server.id).get("server") != server.id:
                raise RuntimeError(f"the app did not get to {server.state['url']}")
        self.tour = tour.Tour(server, self.app, 1, None)
        self.tour.check()

    @contextlib.contextmanager
    def playlist(self, kind, items):
        made = self.server.ask("/Playlists", {"Name": "measure_android.py", "Ids": [item["Id"] for item in items], "UserId": self.tour.person, "MediaType": kind})["Id"]
        try:
            yield made
        finally:
            self.server.ask(f"/Items/{made}", method="DELETE")

    @contextlib.contextmanager
    def playing(self, film, playlist=None):
        """Tells how long the film took to come up, without what the server has lead up to it."""
        self.check_here()
        try:
            yield self.play(film, playlist)
        finally:
            with self.finishing():
                try:
                    self.stop()
                finally:
                    self.tour.forget(film)
                    time.sleep(TELL_SECONDS)

    @contextlib.contextmanager
    def tuned(self, number):
        """Channels and recordings are on as soon as they are opened."""
        self.check_here()
        try:
            self.app.do("go", "home")
            self.app.do("open", number)
            # Not with rest(), which would keep the app from hearing anything else until then.
            self.wait_for_picture(number)
            yield self.wait_for(number)
        finally:
            self.stop()
            time.sleep(TELL_SECONDS)

    def finishing(self):
        """Around what changes a test server and what puts it back. Where the app closes at once for whoever wants the device, all of
        that is still done after it."""
        return contextlib.nullcontext()

    def stop(self):
        # For somebody who wants the device it is closed already.
        if not isinstance(sys.exc_info()[1], InUse):
            self.app.do("key", "stop")
            self.app.rest()

    def play(self, film, playlist=None):
        """By itself, or as the first of a playlist."""
        self.app.do("go", "home")
        self.app.do("open", playlist or film["Id"])
        self.app.rest()
        self.app.do("key", "select")
        if self.wait_for_picture().get("playing") != film["Id"]:
            self.app.do("key", "next")
        return self.wait_for(film["Id"])

    def wait_for(self, number):
        now = self.wait_for_picture(number)
        if now.get("playing") != number or now["phase"] == "loading":
            raise RuntimeError(f"did not start ({now.get('phase') or 'nothing on'})")
        return self.app.rest()

    def wait_for_picture(self, number=None):
        return self.wait_until(lambda now: now.get("phase") in ("playing", "paused") and number in (None, now.get("playing")))

    def wait_until(self, is_so):
        """What the app says of itself as soon as that is so, or after the longest wait."""
        end = time.monotonic() + MOST_WAITED
        while not is_so(now := self.app.do("info")) and time.monotonic() < end:
            time.sleep(0.2)
        return now

    @property
    def server(self):
        return self.tour.server

    def look(self):
        properties = {name: self.device.ask(f"getprop {name}").strip() for name in (
            "ro.product.manufacturer", "ro.product.model", "ro.board.platform", "ro.build.version.release", "ro.product.cpu.abilist", "ro.hardware.vulkan",
        )}
        memory = re.search(r"MemTotal:\s+(\d+)", self.device.ask("cat /proc/meminfo"))
        said = {name: self.device.ask(f"dumpsys {name}") for name in ("display", "media.player", "audio", "media.audio_policy", "hdmi_control")}
        for name, text in said.items():
            (self.folder / f"says-{name}.txt").write_text(text)
        screen, decoders = read_screen(said["display"]), read_decoders(said["media.player"])
        outputs, drawer = read_outputs(said["media.audio_policy"]), read_drawer(self.device.do("log"))
        (self.folder / "decoders.txt").write_text("\n".join(decoders) + "\n")
        self.about = [
            f"{properties['ro.product.manufacturer']} {properties['ro.product.model']}, chip {properties['ro.board.platform'] or 'not named'}, {int(memory[1]) >> 10} MB",
            f"Android {properties['ro.build.version.release']}, {properties['ro.product.cpu.abilist']}",
            f"screen {screen['mode']}, also {', '.join(mode for mode in screen['modes'] if mode != screen['mode']) or 'nothing else'}, HDR: {', '.join(screen['hdr']) or 'none'}",
            f"{len(decoders)} decoders, in decoders.txt" if decoders else "says nothing about its decoders, which it only does from Android 10 on",
            f"sound goes to {'; '.join(f'{name} ({', '.join(formats) or 'names no format'})' for name, formats in outputs.items()) or 'nothing that it names'}",
            f"Flutter draws with {drawer or 'something that it does not name'}",
        ]
        self.note("look", {**properties, **screen, "decoders": decoders, "outputs": outputs, "drawer": drawer})
        print(*self.about, sep="\n", flush=True)

    def live(self):
        self.enter(0)
        channels = self.server.ask("/LiveTv/Channels", userId=self.tour.person)["Items"]
        if not channels:
            raise RuntimeError("the first server has no channels")
        # Meanwhile the recording gets long enough to go back in.
        with self.recording() as find_recording:
            for channel, kind in self.in_time("channels", choose_channels(channels)):
                about = f"channel {channel['Number']}, {channel['Name']}: {kind}"
                self.say(about)
                self.attempt(about, lambda: self.watch_channel(channel, kind))
            self.say("a recording that is still running")
            self.attempt("a recording that is still running", lambda: self.watch_recording(find_recording()))

    @contextlib.contextmanager
    def recording(self):
        """Records what nobody else does and what goes on for longest, and leaves nothing of it."""
        on_now = self.server.ask("/LiveTv/Programs", userId=self.tour.person, isAiring="true")["Items"]
        show = max((show for show in on_now if "TimerId" not in show), key=lambda show: show["EndDate"])["Id"]
        timer = None

        def find():
            running = self.server.ask("/LiveTv/Recordings", userId=self.tour.person, isInProgress="true")["Items"]
            return next((recording["Id"] for recording in running if recording.get("TimerId") == timer), None)

        try:
            with self.finishing():
                self.server.ask("/LiveTv/Timers", self.server.ask("/LiveTv/Timers/Defaults", programId=show))
                timer = next(timer["Id"] for timer in self.server.ask("/LiveTv/Timers")["Items"] if timer["ProgramId"] == show)
            yield find
        finally:
            if timer:
                with self.finishing():
                    recording = find()
                    self.server.ask(f"/LiveTv/Timers/{timer}", method="DELETE")
                    time.sleep(END_SECONDS)
                    if recording:
                        self.server.ask(f"/Items/{recording}", method="DELETE")

    def watch_channel(self, channel, kind):
        with self.tuned(channel["Id"]) as answer:
            time.sleep(SETTLE_SECONDS)
            numbers = self.count_pictures()
            session = next(session for session in self.server.ask("/Sessions") if (session.get("NowPlayingItem") or {}).get("Id") == channel["Id"])
            video = next(stream for stream in session["NowPlayingItem"]["MediaStreams"] if stream["Type"] == "Video")
            layer = find_film(numbers["layers"])
            found = {
                "channel": f"{channel['Number']} {channel['Name']}", "kind": kind,
                # The app only knows that the server had to do something with it, and that may be nothing more than another wrapping.
                "picture": "as it was sent" if (session.get("TranscodingInfo") or {}).get("IsVideoDirect", True) else "converted",
                "OK to picture, ms": round(answer.get("moving") or 0) or None,
                "pictures a second": f"{layer['rate']:.1f} of {find_rate(video):.1f}" if layer else None,
            }
            self.device.do("shot", str(self.folder / f"channel-{channel['Number']}.png"))
        self.channels_seen.append(found)
        self.note("channel", {**found, "numbers": numbers})

    def watch_recording(self, recording):
        with self.tuned(recording) as answer:
            for what, *keys in (("opened",), ("Right", "key", "right"), ("Right, held until live", "hold", "right 30")):
                if keys:
                    self.app.do(*keys)
                    self.app.rest()
                now = self.wait_for_picture()
                self.recording_seen.append({
                    "": what, "OK to picture, ms": None if keys else round(answer.get("moving") or 0) or None,
                    "then": now.get("phase"), "at, s": round((now.get("position") or 0) / 1000, 1), "the bar says": " ".join(now.get("highlight") or []),
                })
                time.sleep(SETTLE_SECONDS)
        self.note("recording", {"seen": self.recording_seen})

    def drawing(self):
        self.enter(0)
        # The first way would otherwise be the only one that has to fetch the pictures.
        self.attempt("the first round", lambda: (self.tour.rows(), self.tour.library()))
        film, video = self.find_hardest_film()
        self.say(f"The film is {film['Name']}: {describe_video(video)}")
        ways = list(WAYS)
        notes, watched = {way: tour.Notes() for way in ways}, {way: [] for way in ways}
        # There and back, because whatever else the device does is not the same all the time.
        turns = [way for turn in range(self.times) for way in ways[::-1 if turn % 2 else 1]]
        try:
            for way in self.in_time("turns of drawing", turns):
                self.say(f"Flutter as a {way}")
                self.attempt(way, lambda: self.draw(way, notes[way], watched[way], film, video))
        finally:
            # Also what came before somebody wanted the device.
            for way in ways:
                rows = notes[way].rows()
                self.note(way, {"rows": rows})
                found = {(row["what"].split(",")[0], row["moment"]): row["middle"] for row in rows}
                self.ways[way] = {" ".join(key): found.get(key) for key in SHOWN} | find_middles(watched[way])

    def start_anew(self, way="surface"):
        # Whatever else is on the screen by now belongs to somebody.
        self.check_here()
        self.device.do("start", *WAYS[way])
        self.enter(0)

    def draw(self, way, notes, watched, film, video):
        self.start_anew(way)
        self.tour.notes = notes
        for part in (tour.Tour.open, tour.Tour.rows, tour.Tour.library):
            self.check_here()
            self.attempt(f"{way}, {part.__name__}", lambda: part(self.tour))
        self.note(way, {"drawer": read_drawer(self.device.do("log"))})
        watched.append(self.attempt(f"{way}, a film", lambda: self.watch_with_controls(way, film, video)) or {})

    def list_films(self):
        """Those of the largest library that can be watched for a while."""
        films = self.tour.list_films(self.tour.films, fields="MediaSources", limit=200)["Items"]
        return [(film, video, sound) for film in films for video, sound in [read_film(film)] if video]

    def list_easy_films(self):
        """Every device plays them by itself, so nobody has to wait for the server."""
        return [found for found in self.list_films() if is_easy(*found[1:])]

    def find_hardest_film(self):
        """The one with the most data, unless the server would have to convert it. That says nothing about the device."""
        film, video, _ = max(self.list_films(), key=count_data)
        with contextlib.suppress(RuntimeError), self.playing(film):
            if self.app.do("info")["method"] != "Transcode":
                return film, video
        return max(self.list_easy_films(), key=count_data)[:2]

    def watch_with_controls(self, way, film, video):
        with self.playing(film) as answer:
            still = self.count_pictures()
            # Forgets those from before. Over a film the app is never at rest, so there is nothing to wait for either.
            self.app.do("frames")
            for key in CONTROLS:
                self.app.do("key", key)
                time.sleep(BETWEEN_KEYS)
            missed = self.app.do("frames").get("dropped", 0)
            moving = self.device.read_numbers()
            self.app.do("key", "down")
            self.device.do("shot", str(self.folder / f"controls-{way.replace(', ', '-')}.png"))
        name = (find_film(still["layers"]) or {}).get("name")
        late, late_below = (next((count_late(layer, find_rate(video)) for layer in found["layers"] if layer["name"] == name), None) for found in (still, moving))
        self.note(f"{way}: controls over {film['Name']}", {"still": still, "moving": moving, "missed": missed})
        return {
            "play a film moving": answer.get("moving"),
            "controls over a film missed": missed, "film late below them": late_below, "film late without them": late,
            "processor during a film, % of one": still["processor"] / WATCH_SECONDS, "memory during a film, MB": still["memory"],
        }

    def count_pictures(self):
        self.device.begin()
        time.sleep(WATCH_SECONDS)
        return self.device.read_numbers()

    def films(self):
        for index, (folder, _) in enumerate(self.servers):
            self.attempt(f"films of {folder}", lambda: self.watch_all(index))

    def watch_all(self, index):
        self.enter(index)
        found = self.server.ask("/Items", userId=self.tour.person, includeItemTypes="Movie,Episode,Video", recursive="true", sortBy="SortName", fields="MediaSources", limit=1000)["Items"]
        chosen = choose_films(found, {found[kind] for found in self.films_seen for kind in ("video", "sound")})
        for film, video, sound in self.in_time(f"films of {self.server.state['url']}", chosen):
            about = f"{film['Name']}: {describe_video(video)}, {describe_sound(sound)}"
            self.say(about)
            if self.attempt(about, lambda: self.watch(film, video, sound)) == "DirectPlay":
                self.played.setdefault(index, []).append((film, video))

    def watch(self, film, video, sound):
        with self.playing(film) as answer:
            time.sleep(SETTLE_SECONDS)
            numbers, now = self.count_pictures(), self.app.do("info")
            layer, rate = find_film(numbers["layers"]), find_rate(video)
            found = {
                "film": film["Name"], "video": describe_video(video), "sound": describe_sound(sound), "played": now.get("method"),
                "OK to picture, ms": round(answer.get("moving") or 0) or None,
                "pictures a second": f"{layer['rate']:.1f} of {rate:.1f}" if layer else None, "late": layer and count_late(layer, rate),
                "screen": read_screen(self.device.ask("dumpsys display"))["mode"],
                "colours": read_colours(self.device.ask("dumpsys SurfaceFlinger")), "sound out": read_sound(self.device.ask("dumpsys media.audio_flinger")),
            }
            self.device.do("shot", str(self.folder / f"film-{len(self.films_seen) + 1:02}.png"))
        self.films_seen.append(found)
        self.note("film", {**found, "numbers": numbers})
        return found["played"]

    def next(self):
        if not self.played:
            self.enter(0)
            self.played[0] = [(film, video) for film, video, _ in self.list_films()]
        index = max(self.played, key=lambda index: sum(is_4k(video) for _, video in self.played[index]))
        self.enter(index)
        films = choose_heavy_films(self.played[index])
        self.say(f"Next, {len(films) - 1} times")
        try:
            with self.playlist("Video", [film for film, _ in films]) as playlist, self.playing(films[0][0], playlist):
                for film, video in self.in_time("times Next", films[1:]):
                    self.check_here()
                    self.app.do("key", "next")
                    self.app.rest()
                    self.next_seen.append(self.watch_next(film, video))
        finally:
            for film, _ in films[1:]:
                self.tour.forget(film)
        self.note("next", {"seen": self.next_seen})

    def watch_next(self, film, video):
        found = {"film": film["Name"], "video": describe_video(video)}
        try:
            moving = self.wait_for(film["Id"]).get("moving")
        except RuntimeError as error:
            return {**found, "played": str(error), "Next to picture, ms": None, "pictures a second": None}
        layer = find_film(self.count_pictures()["layers"])
        return {
            **found, "played": self.app.do("info").get("method"), "Next to picture, ms": round(moving or 0) or None,
            "pictures a second": f"{layer['rate']:.1f} of {find_rate(video):.1f}" if layer else None,
        }

    def away(self):
        # It may still be drawn in another way.
        self.start_anew()
        film = max((film for film, *_ in self.list_easy_films()), key=lambda film: film["RunTimeTicks"])
        for is_ended in (False, True):
            self.say(f"Home during {film['Name']}{', and Android ends the app' if is_ended else ''}")
            # The server keeps no place at the beginning of a film.
            self.server.ask(f"/UserItems/{film['Id']}/UserData", {"PlaybackPositionTicks": film["RunTimeTicks"] // 2, "Played": False}, userId=self.tour.person)
            time.sleep(tour.REFRESH_SECONDS)
            with self.playing(film):
                time.sleep(SETTLE_SECONDS)
                freed = self.press_home()
                time.sleep(AWAY_SECONDS)
                if is_ended:
                    self.device.ask(f"am kill {APP}")
                place = self.server.ask(f"/Items/{film['Id']}", userId=self.tour.person)["UserData"]["PlaybackPositionTicks"] / 10**7
                self.device.ask(f"am start -n {APP}/io.github.zackpollard.allsorts.MainActivity")
                time.sleep(2 * SETTLE_SECONDS)
                now = self.wait_for_picture()
            self.away_seen.append({
                "": "ended by Android" if is_ended else "only away", "all free after, ms": freed, "place on the server, s": round(place, 1),
                "then": now.get("phase") or "nothing on", "at, s": round((now.get("position") or 0) / 1000, 1),
            })
        self.note("away", {"seen": self.away_seen})

    def press_home(self):
        """How long the app then keeps a decoder or its claim to the sound. The device looks by itself, because asking takes longer."""
        return int(self.device.ask(
            f"""pid=$(pidof {APP}); input keyevent KEYCODE_HOME; began=$(date +%s%3N)
            for turn in $(seq 40); do
              decoders=$(dumpsys media.resource_manager | sed '/vents* logs/,$d' | sed -n "/Pid: $pid$/,/Pid: /p" | grep -c 'Name: ')
              claims=$(dumpsys audio | sed -n '/Audio Focus stack/,/^$/p' | grep -c 'pack: {APP}')
              [ "$decoders$claims" = 00 ] && break
              sleep 0.1
            done
            echo $(($(date +%s%3N) - began))"""
        ))

    def music(self):
        self.enter(0)
        songs = self.server.ask("/Items", userId=self.tour.person, includeItemTypes="Audio", recursive="true", limit=200)["Items"]
        if not songs:
            raise RuntimeError("the first server has no music")
        enough = 60 * (MUSIC_MINUTES + 1) // (sum(song["RunTimeTicks"] for song in songs) // 10**7) + 1
        self.say(f"Music for {MUSIC_MINUTES} minutes")
        with self.playlist("Audio", songs * enough) as playlist:
            try:
                self.app.do("go", "home")
                self.app.do("open", playlist)
                self.app.rest()
                self.app.do("key", "select")
                self.app.rest()
                self.music_seen = [self.listen(), self.describe_screensaver()]
            finally:
                self.stop()
        self.note("music", {"seen": self.music_seen})

    def listen(self):
        """How long the screen and the music went on by themselves."""
        began = time.monotonic()
        while (passed := (time.monotonic() - began) / 60) < MUSIC_MINUTES:
            time.sleep(LOOK_SECONDS)
            if (wakefulness := self.device.wakefulness) != "Awake":
                return f"After {passed:.0f} min the device was {wakefulness.lower()}."
            self.check_here()
            # Not at once, because the next song may just be loading.
            if (phase := self.wait_for_picture().get("phase")) != "playing":
                return f"After {passed:.0f} min the music was {phase or 'gone'}."
        return f"After {MUSIC_MINUTES} min the app was still on the screen and played."

    def describe_screensaver(self):
        said = self.device.ask("settings get system screen_off_timeout").strip()
        if not said.isdigit():
            return "The device does not say when its screensaver begins."
        minutes = int(said) // 60000
        return f"Left alone, the device begins its screensaver after {minutes} min" + (", so this shows nothing." if minutes >= MUSIC_MINUTES else ".")

    def sum_up(self):
        lines = [f"# {self.about[0] if self.about else self.device.address}, {time.strftime('%Y-%m-%d %H:%M')}", *(f"- {line}" for line in self.about[1:])]
        if self.broken_off:
            lines += ["", "## Broken off", f"- {self.broken_off}", f"- Not done, or not to its end: {', '.join(self.ahead)}"]
        for title, *found in self.list_tables():
            lines += ["", f"## {title}", *found]
        if self.left_out:
            lines += ["", "## What there was no time for", *(f"- {line}" for line in self.left_out)]
        if self.wrong:
            lines += ["", "## What went wrong", *(f"- {line}" for line in self.wrong)]
        lines += ["", "## What only eyes and ears can tell", *(f"{number}. {question}" for number, question in enumerate(self.ask_people(), 1))]
        return "\n".join(lines) + "\n"

    def list_tables(self):
        """Each with its title and its lines, as far as there is something in it."""
        if self.ways:
            rows = [{"": what, **{way: write_number(found.get(what)) for way, found in self.ways.items()}} for what in max(self.ways.values(), key=len)]
            yield "Ways of drawing", "Milliseconds, except for what is counted: missed by the app, and late in the film.", "", *draw_table(rows)
        if self.channels_seen:
            yield "Channels", "Of a picture in halves the device may make one or two.", "", *draw_table(self.channels_seen)
        if self.recording_seen:
            yield "A recording that is still running", "", *draw_table(self.recording_seen)
        if self.films_seen:
            yield "Films", "Late are the pictures of the film that came after a gap.", "", *draw_table(self.films_seen)
        if self.next_seen:
            yield "Next, from one film to another", "", *draw_table(self.next_seen)
        if self.away_seen:
            yield "Left with Home", "", *draw_table(self.away_seen)
        if self.music_seen:
            yield "Music", *(f"- {line}" for line in self.music_seen)

    def ask_people(self):
        wide = [found["film"] for found in self.films_seen if found["played"] != "Transcode" and "SDR" not in found["video"].split()]
        if wide:
            yield f"Did the TV show its sign for HDR or Dolby Vision, and were the colours right, with: {', '.join(wide)}?"
        sounds = [found["film"] for found in self.films_seen if not found["sound out"].startswith(("PCM", "nothing"))]
        if sounds:
            yield f"Was there sound, and did the receiver name it, with: {', '.join(sounds)}?"
        halves = [found["channel"] for found in self.channels_seen if is_in_halves(found["kind"]) and found["picture"] != "converted"]
        if halves:
            yield f"Did whatever moves fast have straight edges without combs, and the right speed, on: {', '.join(halves)}?"
        if self.films_seen:
            yield "Did lips and voices go together?"
            yield "Did slow movements in a film run evenly, and did the screen go black for a moment when one began?"
        if self.ways:
            yield "Did the menus feel different between the four ways of drawing?"
        yield "Is anything cut off at the edges of the screen? In a long library all letters at the right have to be there."


def is_in_halves(kind):
    """Whether each picture is sent as every other line, and then the lines between them."""
    return live_tv.FORMATS[kind][2]


def choose_channels(channels):
    """One of each kind that live_tv.py sends, those in halves first."""
    kinds, chosen = {channel.number: channel.format for channel in live_tv.CHANNELS if channel.number}, {}
    for channel in channels:
        if kind := kinds.get(channel.get("Number")):
            chosen.setdefault(kind, channel)
    return sorted(((channel, kind) for kind, channel in chosen.items()), key=lambda found: not is_in_halves(found[1]))


def find_middles(rows):
    """Of each column, without what is missing."""
    columns = {name: [row[name] for row in rows if row.get(name) is not None] for name in dict.fromkeys(name for row in rows for name in row)}
    return {name: statistics.median(values) if values else None for name, values in columns.items()}


def write_number(value):
    """A half matters among a few pictures left out, and nowhere else."""
    return value if value is None else f"{value:g}" if value < 10 else f"{value:.0f}"


def draw_table(rows):
    lines = [list(rows[0]), ["---"] * len(rows[0]), *([("" if value is None else str(value)) for value in row.values()] for row in rows)]
    return ["| " + " | ".join(line) + " |" for line in lines]


# How many minutes each may take. What one leaves over goes to those after it. Those with none have a time of their own, and
# are only there when somebody asks for them.
PARTS = {"look": 1, "live": 3, "films": 11, "next": 2, "drawing": 9, "away": 2, "music": 0}


def serve(device, folder):
    """Listens to the app, which reaches this PC as if it was the device itself."""
    try:
        device.do("reverse", str(bridge.PORT))
    except RuntimeError as error:
        # Some older ones only let whoever is on a cable do that.
        print(f"{error}\nSo the app has to know the address of this PC: DEV_BRIDGE=http://<address>:{bridge.PORT} tool/build_android.sh")
    return bridge.listen(device.host, folder)


def turn_volume(volume):
    """The first is for the oldest ones. Android 16 takes the second and may do nothing, and only the third is sure to do it there."""
    return "\n".join(f"{tool} {volume}" for tool in ("media volume --stream 3 --set", "cmd media_session volume --stream 3 --set", "cmd audio set-volume 3"))


def write_return(volume, was_asleep):
    """Waits on the device for a word from this PC, or for the way to this PC to end. So it also happens without this PC."""
    steps = [f"am force-stop {APP}", "dumpsys SurfaceFlinger --timestats -disable -clear"]
    if volume:
        steps.append(turn_volume(volume))
    if was_asleep:
        steps.append('[ "$word" = used ] || input keyevent KEYCODE_SLEEP')
    return "\n".join(("trap '' HUP", "read word", "{", *steps, "} >/dev/null 2>&1", "true"))


class Loan:
    """The device, which in the end is as it was before, whatever ended it."""

    def __init__(self, device, is_aloud):
        self.device, self.is_aloud = device, is_aloud

    def __enter__(self):
        self.volume = 0 if self.is_aloud else read_volume(self.device.ask("dumpsys audio"))
        self.back = self.device.open(write_return(self.volume, self.device.wakefulness != "Awake"))
        if self.volume:
            self.device.ask(turn_volume(0))
            if read_volume(self.device.ask("dumpsys audio")):
                print("The volume cannot be turned down from here, so films and music will be heard.")
        return self

    def give_back(self, word):
        """Only the first word counts."""
        with contextlib.suppress(OSError, ValueError):
            self.back.stdin.write(f"{word}\n")
            self.back.stdin.close()

    def __exit__(self, *_):
        self.give_back("done")
        with self.back:
            try:
                is_back = self.back.wait(LEAVE_SECONDS) == 0
                volume = self.volume and read_volume(self.device.ask("dumpsys audio"))
            except (RuntimeError, subprocess.TimeoutExpired):
                is_back = False
                self.back.kill()
        if not is_back:
            print("The way to the device is gone. It puts itself back as it was before, but that cannot be seen from here.")
            if self.volume:
                print(f"Its volume was at {self.volume}. If it started again meanwhile, that has to be turned up by hand.")
        elif volume != self.volume:
            print(f"The volume was at {self.volume} before and is at {volume} now.")


@contextlib.contextmanager
def hearing(device, on_key):
    """Tells of every key that somebody presses. Gives what listens on the device, which goes on for as long as this does, or
    nothing when the device does not say."""
    has_begun = threading.Event()

    def listen():
        for line in events.stdout:
            # Before anything else it names the remotes. A device that cannot listen says something too.
            if "add device" in line:
                has_begun.set()
            if key := read_key(line):
                on_key(key)

    # With a terminal of its own it ends there together with this one.
    with device.open("getevent -l", "-tt") as events:
        listener = threading.Thread(target=listen)
        listener.start()
        try:
            if not has_begun.wait(LISTEN_SECONDS):
                print("The device does not say when a key of its remote is pressed. So this only stops when something else is on its screen.")
            yield events if has_begun.is_set() else None
        finally:
            events.kill()
            listener.join()


@contextlib.contextmanager
def watching(device, loan):
    """Ends everything here as soon as somebody presses a key. Also when the way to the device was gone for a moment, because it
    has put itself back by then, and a key would no longer be heard."""
    reasons, is_first, is_over = [], threading.Lock(), threading.Event()

    def end(reason):
        if is_first.acquire(blocking=False):
            reasons.append(reason)
            loan.give_back("used")
            signal.pthread_kill(threading.main_thread().ident, signal.SIGUSR1)

    def interrupt(*_):
        if not is_over.is_set():
            raise InUse(reasons[0])

    def watch_way(shells):
        while not is_over.wait(WAY_SECONDS):
            if any(shell.poll() is not None for shell in shells):
                return end("The way to the device was gone for a moment, so a key would no longer be heard")

    before = signal.signal(signal.SIGUSR1, interrupt)
    try:
        with hearing(device, lambda key: end(f"Somebody pressed {key}")) as events:
            watcher = threading.Thread(target=watch_way, args=([loan.back, events] if events else [loan.back],))
            watcher.start()
            try:
                yield
            finally:
                is_over.set()
                watcher.join()
    finally:
        signal.signal(signal.SIGUSR1, before)


def reach(options):
    device = Device(options.address)
    options.folder.mkdir(parents=True, exist_ok=True)
    if device.ip:
        print(device.do("connect").strip())
    device.check_free()
    return device


def start(device, package):
    device.do("key", "wake")
    if package:
        device.do("install", str(package))
    device.do("start")
    time.sleep(START_SECONDS)


def run(options):
    device = reach(options)
    parts = [part for part in PARTS if (part in options.only if options.only else PARTS[part])]
    evening = Evening(device, options.folder, options.servers, options.times, parts=parts)
    with Loan(device, options.aloud) as loan:
        listening = serve(device, options.folder)
        try:
            with watching(device, loan):
                start(device, options.package)
                evening.go_through()
        except BaseException as error:
            evening.broken_off = str(error) or type(error).__name__
            if not isinstance(error, InUse):
                raise
            loan.give_back("used")
            sys.exit(f"{error}. So this ends here.")
        finally:
            # First what needs no device, because that may be gone by now.
            listening.terminate()
            table = evening.sum_up()
            (options.folder / "table.md").write_text(table)
            print("", table, sep="\n")


def try_keys(options):
    """The device tells the name of the key, the app what it heard, and the screen whether something else came up."""
    device, app, pressed, found = reach(options), tour.App(), queue.Queue(), []
    with Loan(device, is_aloud=False) as loan:
        listening = serve(device, options.folder)
        try:
            with hearing(device, pressed.put):
                start(device, options.package)
                app.do("heard")
                print(f"Press each key once, but not the one that turns it off, and wait for its line. {LAST_KEY_SECONDS} seconds after the last one this ends.")
                with contextlib.suppress(queue.Empty):
                    while True:
                        found.append(follow_key(device, app, pressed.get(timeout=LAST_KEY_SECONDS)))
                        print("  ".join(found[-1].values()), flush=True)
        finally:
            listening.terminate()
            loan.give_back("used")
            if found:
                (options.folder / "keys.md").write_text("\n".join(draw_table(found)) + "\n")


def follow_key(device, app, key):
    time.sleep(KEY_SECONDS)
    front = device.find_front()
    if front != APP:
        device.ask(f"am start -n {APP}/io.github.zackpollard.allsorts.MainActivity")
    return {"key": key, "the app heard": ", ".join(app.do("heard")["keys"]) or "nothing", "on the screen": "the app" if front == APP else front or "nothing"}


def write_numbers(options):
    with options.file.open("a") as file:
        file.write(json.dumps(Device(options.address).read_numbers()) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(required=True)
    runs = commands.add_parser("run")
    runs.add_argument("address")
    runs.add_argument("folder", type=pathlib.Path)
    runs.add_argument("servers", type=pathlib.Path, nargs="+")
    runs.add_argument("--package", type=pathlib.Path)
    runs.add_argument("--only", type=lambda text: set(text.split(",")))
    runs.add_argument("--times", type=int, default=2)
    runs.add_argument("--aloud", action="store_true")
    runs.set_defaults(do=run)
    keys = commands.add_parser("keys")
    keys.add_argument("address")
    keys.add_argument("folder", type=pathlib.Path)
    keys.add_argument("--package", type=pathlib.Path)
    keys.set_defaults(do=try_keys)
    numbers = commands.add_parser("numbers")
    numbers.add_argument("address")
    numbers.add_argument("file", type=pathlib.Path)
    numbers.set_defaults(do=write_numbers)
    options = parser.parse_args()
    if unknown := (getattr(options, "only", None) or set()) - set(PARTS):
        parser.error(f"There is no part {', '.join(sorted(unknown))}")
    options.do(options)


if __name__ == "__main__":
    main()
