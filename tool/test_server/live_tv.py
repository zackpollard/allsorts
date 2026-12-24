#!/usr/bin/env python3
"""Gives a test server made by start.py live TV: a fake tuner with channels, a guide and endless streams.

Usage: live_tv.py serve [--port 18190] [--address 172.17.0.1]
       live_tv.py configure <data dir> [--port 18190] [--address 172.17.0.1]

"serve" runs until it is stopped. It listens on this PC's address inside Docker, which containers
can reach and the rest of the network cannot. "configure" needs it running, and tells the Jellyfin
server about it. Repeating that adds nothing twice and fetches a fresh guide.
"""
import argparse, datetime, functools, http.server, itertools, json, pathlib, random, re, signal, subprocess, sys, time, typing, urllib.parse, urllib.request
import xml.etree.ElementTree as xml

PLAYLIST, GUIDE, RECORDINGS = "/live_tv.py/channels.m3u", "/live_tv.py/guide.xml", "/config/recordings"
IDENTITY = 'MediaBrowser Client="test-server", Device="setup", DeviceId="setup", Version="1"'
MINUTE, HOUR, DAY = datetime.timedelta(minutes=1), datetime.timedelta(hours=1), datetime.timedelta(days=1)
PAST, FUTURE = 6 * HOUR, 3 * DAY
DAY_STARTS = 6
STALLED_READER_SECONDS = 30


class Channel(typing.NamedTuple):
    number: str | None
    name: str
    group: str
    schedule: str | None
    format: str = "1080p"

    @property
    def id(self):
        return re.sub("[^a-z0-9]+", "-", self.name.lower())


class Show(typing.NamedTuple):
    title: str
    minutes: int
    categories: str
    plot: str = ""
    seasons: int = 0
    episodes: int = 0
    year: int | None = None


CHANNELS = [Channel(*row) for row in [
    ("1", "Harbour One", "Entertainment", "general"),
    ("2", "Harbour Two", "Entertainment", "general", "720p50"),
    ("3", "Northlight", "Entertainment", "general"),
    ("4", "Meridian", "Entertainment", "general"),
    ("5", "Fiveways", "Entertainment", "general", "720p50"),
    ("6", "Juniper", "Entertainment", "general"),
    ("7", "Old Town TV", "Regional", "general", "576i MPEG-2"),
    ("8", "Coast & Country", "Regional", "general", "1080i MPEG-2"),
    ("9", "Télé Océan", "Regional", "general"),
    ("10.1", "Lantern", "Entertainment", "general"),
    ("10.2", "Lantern Extra", "Entertainment", "general", "576p"),
    ("20", "Reel One", "Films", "film"),
    ("21", "Reel Two", "Films", "film"),
    ("22", "Matinee", "Films", "film"),
    ("23", "Midnight Cinema", "Films", "film"),
    ("24", "World Screen", "Films", "film"),
    ("25", "Silver Classics", "Films", "film", "576p"),
    ("40", "Meridian News", "News", "news", "720p50"),
    ("41", "World Report", "News", "news"),
    ("42", "Parliament Live", "News", "parliament", "576p"),
    ("50", "Touchline 1", "Sport", "sport", "720p50"),
    ("51", "Touchline 2", "Sport", "sport", "720p50"),
    ("52", "Touchline 3", "Sport", "sport", "720p50"),
    ("53", "Paddock", "Sport", "sport"),
    ("54", "Ringside", "Sport", "sport"),
    ("70", "Kite Club", "Children", "children"),
    ("71", "Kite Club Junior", "Children", "children", "720p50"),
    ("72", "Marmalade", "Children", "children"),
    ("73", "Puddle", "Children", "children", "576p"),
    ("80", "Fathom", "Documentary", "documentary"),
    ("81", "Terra Firma", "Documentary", "documentary"),
    ("82", "The Archive", "Documentary", "documentary", "576p"),
    ("83", "Workshop", "Documentary", "documentary"),
    ("84", "Weir", "Documentary", "documentary", "1080i"),
    ("85", "Tideway", "Documentary", "documentary", "1080p HEVC"),
    ("90", "Backbeat", "Music", "music"),
    ("91", "Nocturne", "Music", "music"),
    ("100", "Larder", "Lifestyle", "food"),
    ("101", "Shopfront", "Lifestyle", "shopping", "576p"),
    ("500", "Slow Water", "Lifestyle", "slow"),
    ("501", "Quick Bites", "Lifestyle", "short", "720p50"),
    ("999", "The Really Rather Long Channel Name Television Network", "Regional", "general"),
    (None, "Test Card", "Regional", None),
]]

# Picture size, frames a second, whether interlaced, video encoding, sound encoding.
H264 = ["-c:v", "libx264", "-preset", "superfast", "-profile:v", "high"]
HEVC = ["-c:v", "libx265", "-preset", "ultrafast", "-x265-params", "log-level=error"]
MPEG2 = ["-c:v", "mpeg2video", "-flags", "+ildct+ilme"]
AAC, AC3 = ["-c:a", "aac", "-b:a", "128k", "-ac", 2], ["-c:a", "ac3", "-b:a", "384k"]
FORMATS = {
    "1080p": ("1920x1080", 25, False, [*H264, "-b:v", "5M"], AAC),
    "720p50": ("1280x720", 50, False, [*H264, "-b:v", "4M"], AAC),
    "1080p HEVC": ("1920x1080", 25, False, [*HEVC, "-b:v", "3M"], [*AC3, "-ac", 6]),
    "576p": ("720x576", 25, False, [*H264, "-b:v", "2M"], AAC),
    "1080i": ("1920x1080", 25, True, [*H264, "-flags", "+ildct+ilme", "-b:v", "8M"], [*AC3, "-ac", 6]),
    "1080i MPEG-2": ("1920x1080", 25, True, [*MPEG2, "-b:v", "12M"], [*AC3, "-ac", 6]),
    "576i MPEG-2": ("720x576", 25, True, [*MPEG2, "-b:v", "4M"], [*AC3, "-ac", 2]),
}

# What a channel shows from which hour. Hours run from 6 to 30, because a broadcast day ends at six in the morning.
SCHEDULES = {
    "general": [(6, "news children daytime"), (9, "daytime food quiz"), (13, "daytime drama film"), (17, "news quiz comedy"),
                (19, "drama comedy documentary"), (22, "news film drama"), (25, "film music shopping")],
    "film": [(6, "film")],
    "news": [(6, "news")],
    "parliament": [(6, "news"), (9, "parliament"), (24, "")],
    "sport": [(6, "sport")],
    "children": [(6, "children"), (20, "")],
    "documentary": [(6, "documentary")],
    "music": [(6, "music")],
    "food": [(6, "food"), (12, "food daytime"), (26, "shopping")],
    "shopping": [(6, "shopping")],
    "slow": [(6, "slow")],
    "short": [(6, "short")],
}
SHOWS = {pool: [Show(*row) for row in rows] for pool, rows in {
    # The library of the test server holds this series too, so recording can skip episodes that are already there.
    "drama": [("Harbour Lights", 60, "Drama", "A keeper, a harbour and a light that will not go out.", 2, 3),
              ("Harbour Road", 30, "Soap,Drama", "Life, love and parking disputes on one long street.", 40, 50),
              ("Night Ferry", 60, "Crime,Drama", "A detective works the last boat of the evening.", 4, 8),
              ("The Assize", 90, "Crime,Drama", "One courtroom, one case, no easy answers.", 6, 4),
              ("Ward Nine", 45, "Medical,Drama", "The night shift nobody asked for.", 12, 20),
              ("Saltmarsh", 60, "Drama,History", "Three generations farm land the sea wants back.", 3, 6),
              ("The Understudy", 50, "Thriller,Drama", "She knows every line, including the ones that were cut.", 1, 6)],
    "comedy": [("Flat Eleven", 30, "Comedy", "Four tenants share one key.", 5, 6),
               ("Lost Property", 25, "Comedy", "Everything ends up in the same basement.", 3, 8),
               ("Nobody's Uncle", 30, "Comedy", "He came for the weekend: that was in March.", 7, 10),
               ("Open All Weekend", 30, "Comedy", "A corner shop, and everybody who should be somewhere else.", 4, 6)],
    "quiz": [("Beat the Bell", 45, "Quiz,Entertainment", "Sixty seconds, ten questions and a very loud bell.", 9, 60),
             ("The Long List", 30, "Quiz,Entertainment", "Name them all, or go home.", 4, 40),
             ("Odd One In", 60, "Quiz,Comedy", "Four strangers. One of them made it all up.", 6, 12)],
    "daytime": [("Under the Hammer", 60, "Property", "Buyers find out what the survey left out.", 14, 30),
                ("Attic Finds", 45, "Antiques", "Experts value what the family had forgotten.", 22, 25),
                ("A Place by the Water", 60, "Travel,Property", "Couples look for a new life beside a lake.", 8, 20),
                ("The Repair Bench", 60, "Crafts", "Broken heirlooms and patient hands.", 5, 25),
                ("Doorstep", 30, "Consumer", "Reporters knock until somebody answers.", 10, 30),
                ("Garden Rescue Squad", 45, "Gardening", "One day, one digger and a great deal of rain.", 9, 15)],
    "food": [("Market to Table", 30, "Cooking", "Three ingredients and half an hour.", 6, 30),
             ("The Bread Trail", 60, "Cooking,Travel", "Every village has its own loaf.", 2, 8),
             ("Kitchen Disasters", 45, "Cooking,Reality", "Smoke alarms at the ready.", 5, 12),
             ("Sunday Best", 90, "Cooking", "Long lunches for long tables.", 3, 10)],
    "documentary": [("Deep Time", 60, "Documentary,Science", "The Earth's story, told by its rocks.", 3, 6),
                    ("Great Bridges", 60, "Documentary,Engineering", "How they stand up, and why some did not.", 5, 10),
                    ("The Quiet Forest", 50, "Documentary,Nature", "A year among the oldest trees.", 1, 4),
                    ("Lost Railways", 30, "Documentary,History", "Walking the lines that closed.", 8, 12),
                    ("Night Sky", 30, "Documentary,Science", "What to look for this month, clouds permitting.", 20, 12),
                    ("The Long Voyage", 90, "Documentary,History", "Letters home from ships that took years to return.", 1, 5)],
    "children": [("Pip and the Lighthouse", 10, "Children,Animation", "Pip learns something new about the sea.", 3, 26),
                 ("Robot Pond", 20, "Children,Animation", "Small robots, big puddles.", 4, 20),
                 ("The Moonwalkers", 50, "Children,Adventure", "Five friends and a borrowed rocket.", 2, 13),
                 ("Make It, Break It", 45, "Children,Entertainment", "Build it well, because someone will drop it.", 6, 15),
                 ("Bedtime Tales", 10, "Children", "One story, then lights out.", 9, 50),
                 ("Captain Crumb", 20, "Children,Animation", "The untidiest pirate on the seven seas.", 5, 26)],
    "music": [("Studio Sessions", 60, "Music", "One band, one take.", 11, 12), ("Hits Through the Night", 180, "Music")],
    "news": [("News Bulletin", 5, "News"), ("The News Hour", 60, "News", "The day's stories in full, with reports from around the world."),
             ("Business Briefing", 30, "News,Business", "Markets, companies and money."),
             ("World in Focus", 60, "Current affairs", "One story, looked at properly.")],
    "parliament": [("Parliament Live", 240, "News,Politics", "Coverage of the day's debates."), ("Committee Room", 120, "News,Politics")],
    "sport": [("Premier Hockey", 150, "Sports,Hockey"), ("League Football", 135, "Sports,Football"), ("Night Races", 180, "Sports,Motorsport"),
              ("World Open Golf", 360, "Sports,Golf"), ("Championship Boxing", 120, "Sports,Boxing"), ("Sports Desk", 30, "Sports,News")],
    "shopping": [("Shopfront Through the Night", 240, "Shopping"), ("Gadget Hour", 60, "Shopping")],
    "slow": [("The Canal, End to End", 720, "Nature", "Twelve hours aboard a narrow boat. " + "Nothing happens, slowly, and the reeds go by. " * 12)],
    "short": [("One Minute Recipe", 1, "Cooking"), ("Two Minute Tidy", 2, "Lifestyle"), ("Weather", 3, "News"), ("Pocket Poem", 4, "Arts"),
              ("Quick Quiz", 5, "Quiz"), ("Long Lunch", 25, "Cooking")],
}.items()}
EPISODE_TITLES = ["Low Tide", "The Letter", "A Borrowed Coat", "Second Post", "Nothing to Declare", "The Wrong Platform", "Half a Map", "Old Friends",
                  "Paper Boats", "The Visitor", "Snow on the Line", "Three Doors Down", "The Last Bus", "What the Gardener Saw", "Loose Change", "Home by Ten"]
TOWNS = ["Easton", "Westbury", "Port Alder", "Kingsmere", "Holloway", "St Brannock", "Redcliffe", "Northam"]


def make_film(title):
    rng = random.Random(title)
    lead, place = rng.choice(["A widowed engineer", "A failed magician", "The youngest of four sisters", "A retired spy"]), rng.choice(["home", "north", "to sea", "underground"])
    genre = rng.choice(["Drama", "Thriller", "Comedy", "Science fiction", "Romance", "Western"])
    return Show(title, rng.randrange(80, 175, 5), f"Movie,{genre}", f"{lead} heads {place}, and finds that somebody got there first.", year=rng.randrange(1938, 2026))


SHOWS["film"] = [make_film(f"The {first} {second}") for first, second in itertools.product(
    ["Amber", "Borrowed", "Crooked", "Distant", "Eleventh", "Forgotten", "Hollow", "Silent"],
    ["Bridge", "Carnival", "Embassy", "Garden", "Harvest", "Island", "Passenger", "Winter"])]
PICTURES = {show.title: show for pool in SHOWS.values() for show in pool if "News" not in show.categories}


def broadcast_day(channel, date):
    """Yields start, end, show, flags and episode. The same day always comes out the same, or timers would lose their programme."""
    rng = random.Random(f"{channel.id} {date}")
    opening = start = datetime.datetime.combine(date, datetime.time(DAY_STARTS), datetime.UTC)
    show, aired = None, []
    while True:
        hour = DAY_STARTS + (start - opening) / HOUR
        pools = next(pools for since, pools in reversed(SCHEDULES[channel.schedule]) if hour >= since).split()
        choices = [[each for each in SHOWS[pool] if start + each.minutes * MINUTE <= opening + DAY] for pool in rng.sample(pools, len(pools))]
        choices = next(filter(None, choices), None)
        if not choices:
            return
        show = rng.choice([each for each in choices if each is not show] or choices)
        end = start + show.minutes * MINUTE
        evening = 18 <= hour < 24
        flags, episode = set(), None
        if show.seasons:
            # A new episode every evening. The rest of the day repeats yesterday's, then the one before, and so on.
            before = aired.count((show, evening))
            aired.append((show, evening))
            number = date.toordinal() + random.Random(show.title).randrange(1000) - (0 if evening else 1 + before)
            episode = (number // show.episodes % show.seasons, number % show.episodes)
            flags = {"previously-shown"} if before or not evening else {"new", "premiere"} if episode[1] == 0 else {"new"}
        elif show.year and rng.random() < 0.15:
            flags = {"premiere"}
        elif show.year or "Sports" in show.categories and not 11 <= hour < 24:
            flags = {"previously-shown"}
        elif "News" in show.categories or "Sports" in show.categories:
            flags = {"live"}
        yield start, end, show, flags, episode
        # About once a day a channel has nothing to announce for a while.
        start = end + (rng.choice([5, 20, 90]) if rng.random() < show.minutes / 1440 else 0) * MINUTE


def make_guide(base):
    now = datetime.datetime.now(datetime.UTC)
    guide = xml.Element("tv", {"generator-info-name": "live_tv.py"})
    listed = [channel for channel in CHANNELS if channel.schedule]

    def add(parent, tag, text=None, **attributes):
        xml.SubElement(parent, tag, attributes).text = text

    for channel in listed:
        entry = xml.SubElement(guide, "channel", id=channel.id)
        add(entry, "display-name", channel.name)
        add(entry, "icon", src=f"{base}/logos/{channel.id}.png")
    dates = [now.date() + days * DAY for days in range(-1, FUTURE.days + 1)]
    for channel, date in itertools.product(listed, dates):
        for start, end, show, flags, episode in broadcast_day(channel, date):
            if end <= now - PAST or start >= now + FUTURE:
                continue
            entry = xml.SubElement(guide, "programme", start=f"{start:%Y%m%d%H%M%S} +0000", stop=f"{end:%Y%m%d%H%M%S} +0000", channel=channel.id)
            add(entry, "title", show.title, lang="en")
            if episode:
                season, index = episode
                add(entry, "sub-title", EPISODE_TITLES[(season * show.episodes + index) % len(EPISODE_TITLES)], lang="en")
                add(entry, "episode-num", f"{season}.{index}.", system="xmltv_ns")
                # Without this, Jellyfin takes the same episode number in two seasons for one episode and records only one of them.
                add(entry, "episode-num", f"EP{list(PICTURES).index(show.title):08}.{season * show.episodes + index + 1:04}", system="dd_progid")
            elif "Football" in show.categories or "Hockey" in show.categories:
                add(entry, "sub-title", " v ".join(random.Random(f"{show.title} {date}").sample(TOWNS, 2)), lang="en")
            if show.plot:
                add(entry, "desc", show.plot, lang="en")
            if show.year:
                add(entry, "date", str(show.year))
                add(xml.SubElement(entry, "rating", system="BBFC"), "value", ["U", "PG", "12", "15", "18"][show.year % 5])
            for category in show.categories.split(","):
                add(entry, "category", category, lang="en")
            if show.title in PICTURES:
                add(entry, "icon", src=f"{base}/pictures/{urllib.parse.quote(show.title)}.jpg")
            for flag in sorted(flags):
                add(entry, flag)
    return xml.tostring(guide, encoding="utf-8", xml_declaration=True)


def make_playlist(base):
    lines = ["#EXTM3U"]
    for channel in CHANNELS:
        details = {"tvg-id": channel.id, "tvg-chno": channel.number, "tvg-logo": channel.schedule and f"{base}/logos/{channel.id}.png", "group-title": channel.group}
        lines += ["#EXTINF:-1 " + " ".join(f'{key}="{value}"' for key, value in details.items() if value) + f",{channel.name}", f"{base}/streams/{channel.id}.ts"]
    return "\n".join(lines).encode()


def text(value, **settings):
    # Escaped twice: once for the setting, once for the chain of filters it is part of.
    for special in ("\\':", "\\'[],;"):
        value = "".join("\\" + letter if letter in special else letter for letter in value)
    return "drawtext=" + ":".join([f"text={value}", *(f"{key}={setting}" for key, setting in settings.items())])


@functools.cache
def draw(title, size, background, kind):
    """A picture with a title on it. Black at zero opacity makes a see-through logo."""
    width = int(size.split("x")[0])
    label = text(title, expansion="none", fontcolor="white", fontsize=min(width // 6, width * 3 // 2 // len(title)), x="(w-tw)/2", y="(h-th)/2")
    return subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", f"{background}:s={size},format=rgba,{label}",
                           "-frames:v", "1", "-c:v", kind, "-f", "image2pipe", "pipe:1"], check=True, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE).stdout


def draw_logo(channel):
    index = CHANNELS.index(channel)
    if index % 2:
        return draw(channel.name, "480x200", "color=c=black@0", "png")
    return draw(channel.name, "300x300", f"color=c=0x{random.Random(channel.id).randrange(0x808080):06x}", "png")


def draw_picture(show):
    first, second = random.Random(show.title).sample(range(0x909090), 2)
    return draw(show.title, "400x600" if show.year else "640x360", f"gradients=c0=0x{first:06x}:c1=0x{second:06x}:nb_colors=2:seed=1", "mjpeg")


def encoder(channel):
    size, rate, interlaced, video, audio = FORMATS[channel.format]
    index = CHANNELS.index(channel)
    look = {"fontcolor": "white", "box": 1, "boxcolor": "black@0.7", "boxborderw": 16, "x": "(w-tw)/2"}
    picture = ",".join([f"testsrc2=size={size}:rate={rate * 2 if interlaced else rate}", f"hue=h={index * 47 % 360}", "setdar=16/9",
                        text(channel.name, expansion="none", fontsize=f"min(h/9\\,w*1.5/{len(channel.name)})", y="h*0.3", **look),
                        text(r"%{localtime:%H\:%M\:%S}", fontsize="h/6", y="h*0.5", **look),
                        *(["interlace=scan=tff:lowpass=off"] if interlaced else [])])
    return ["ffmpeg", "-hide_banner", "-loglevel", "error", "-re", "-f", "lavfi", "-i", picture,
            "-re", "-f", "lavfi", "-i", f"sine=frequency={200 + index * 10}:beep_factor=4:sample_rate=48000",
            *map(str, [*video, "-pix_fmt", "yuv420p", "-g", rate * 2, *audio]),
            "-metadata", f"service_name={channel.name}", "-metadata", "service_provider=live_tv.py", "-f", "mpegts", "pipe:1"]


class Tuner(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        base = "http://{}:{}".format(*self.server.server_address)
        folder, _, name = urllib.parse.unquote(self.path).strip("/").partition("/")
        name = name.rpartition(".")[0]
        channel = next((channel for channel in CHANNELS if channel.id == name), None)
        if self.path == PLAYLIST:
            self.reply("audio/x-mpegurl", make_playlist(base))
        elif self.path == GUIDE:
            self.reply("application/xml", make_guide(base))
        elif folder == "logos" and channel:
            self.reply("image/png", draw_logo(channel))
        elif folder == "pictures" and name in PICTURES:
            self.reply("image/jpeg", draw_picture(PICTURES[name]))
        elif folder == "streams" and channel:
            self.stream(channel)
        else:
            self.send_error(404)

    def reply(self, kind, content=None):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        if content is not None:
            self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content or b"")

    def stream(self, channel):
        self.reply("video/mp2t")
        self.connection.settimeout(STALLED_READER_SECONDS)
        print("opened", channel.name, flush=True)
        with subprocess.Popen(encoder(channel), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as process:
            try:
                while chunk := process.stdout.read1():
                    self.wfile.write(chunk)
            except OSError:
                pass
            finally:
                process.kill()
        print("closed", channel.name, flush=True)

    def log_message(self, *_):
        pass


def serve(address, port):
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    # Jellyfin fetches a picture for every programme, ten at a time. The usual queue of five drops some.
    http.server.ThreadingHTTPServer.request_queue_size = 128
    with http.server.ThreadingHTTPServer((address, port), Tuner) as server:
        print(json.dumps({"tuner": f"http://{address}:{port}{PLAYLIST}", "guide": f"http://{address}:{port}{GUIDE}", "channels": len(CHANNELS)}), flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


def configure(data, tuner):
    state = json.loads((data / "server.json").read_text())

    def call(method, path, body=None):
        request = urllib.request.Request(state["url"] + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                         headers={"Authorization": f'{IDENTITY}, Token="{state["token"]}"', "Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=60) as response:
            content = response.read()
        return json.loads(content) if content else None

    def save(path, known, address, **values):
        """Changes the entry an earlier run made, or adds one. The path tells it apart, as the port may have changed."""
        entry = next((entry for entry in known if (entry[address] or "").endswith(urllib.parse.urlsplit(values[address]).path)), {})
        call("POST", path, {**entry, **values})

    try:
        urllib.request.urlopen(tuner + PLAYLIST, timeout=5).close()
    except OSError as problem:
        sys.exit(f"No tuner at {tuner}: run live_tv.py serve first ({problem})")
    # The server withholds this even from new administrators, and clients then hide their record buttons.
    user = call("GET", "/Users/Me")
    call("POST", f"/Users/{user['Id']}/Policy", {**user["Policy"], "EnableLiveTvManagement": True})
    # Recordings go into the server's configuration folder, so the container needs no extra mount.
    folder = next(folder for folder in data.glob("config-*") if f"{state['version']}.".startswith(folder.name.removeprefix("config-") + "."))
    (folder / "recordings").mkdir(exist_ok=True)
    # Jellyfin leaves an empty folder out of its library, and new recordings would stay hidden until the next full scan.
    (folder / "recordings" / "made-by-live_tv.py").touch()
    settings = call("GET", "/System/Configuration/livetv")
    call("POST", "/System/Configuration/livetv", {**settings, "RecordingPath": RECORDINGS})
    save("/LiveTv/TunerHosts", settings["TunerHosts"], "Url", Type="m3u", FriendlyName="Test tuner", Url=tuner + PLAYLIST)
    began = datetime.datetime.now(datetime.UTC)
    save("/LiveTv/ListingProviders", settings["ListingProviders"], "Path", Type="xmltv", Path=tuner + GUIDE)
    for _ in range(300):
        time.sleep(1)
        task = next(task for task in call("GET", "/ScheduledTasks") if task["Key"] == "RefreshGuide")
        last = task.get("LastExecutionResult")
        # Each change above restarts the refresh, so only a finished one that began after the last change counts.
        if task["State"] == "Idle" and last and last["Status"] == "Completed" and datetime.datetime.fromisoformat(last["StartTimeUtc"]) >= began:
            break
    else:
        sys.exit("The guide was not refreshed in time")
    found = {name: call("GET", f"/LiveTv/{path}limit=0&enableTotalRecordCount=true")["TotalRecordCount"]
             for name, path in (("channels", "Channels?"), ("programmes", "Programs?"), ("on now", "Programs?isAiring=true&"))}
    print(json.dumps({"server": state["url"], "tuner": tuner, "recordings": str(folder / "recordings"), **found}))
    if found["channels"] != len(CHANNELS) or not found["programmes"]:
        sys.exit(f"Expected {len(CHANNELS)} channels with programmes")


def main():
    shared = argparse.ArgumentParser(add_help=False)
    shared.add_argument("--port", type=int, default=18190, help="the port of the tuner, not of the Jellyfin server")
    shared.add_argument("--address", help="where the tuner listens; found by asking Docker if left out")
    parser = argparse.ArgumentParser(description="Live TV for a test server made by start.py.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("serve", parents=[shared])
    commands.add_parser("configure", parents=[shared]).add_argument("data", type=pathlib.Path)
    options = parser.parse_args()
    address = options.address or subprocess.check_output(["docker", "network", "inspect", "bridge", "--format", "{{(index .IPAM.Config 0).Gateway}}"], text=True).strip()
    if options.command == "serve":
        serve(address, options.port)
    else:
        configure(options.data.resolve(), f"http://{address}:{options.port}")


if __name__ == "__main__":
    main()
