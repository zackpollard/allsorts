#!/usr/bin/env python3
"""Goes through the app and writes down how long everything takes, to compare before and after a change.

  tour.py run <folder with server.json> <table to write>    needs bridge.py serve, and the app signed in on that server
      --times 5             how often each thing is done
      --only film,play      only these parts: open rows library search guide play channels
      --against <table>     compares with an earlier run
      --launch "<command>"  starts the app. With it, the app is closed and opened again for the part `open`
  tour.py compare <earlier table> <table>

It presses real keys, plays films and changes to other channels, so it only goes to a server that tool/test_server made.
Afterwards the server knows as much about the films as before. Titles are found by what is on the server.

Milliseconds from the press, or from the launch, until this was on the screen:
  first     the first thing that changed
  page      the page that opened, or that was gone back to
  content   what the page is about
  cards     its first cards, or the programmes of the guide
  picture   the last picture in view
or until it happened:
  engine line platform      the engine began, then our own code, then the device had said what it is
  answered opened moving    the server had said how to play it, the player was ready, its picture moved
and besides:
  slowest   the frame that took longest
  missed    how often the screen had to show a frame again while something moved
  questions inTurn          asked of the server, and how many of those had to wait for another one

It says quicker or slower when the middle lies beyond the worst of the other table, by more than a frame and a tenth.
On this PC other work can make up twice the time, so there: before, after, and before once more.
"""
import argparse, csv, json, os, pathlib, pwd, statistics, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import bridge

# Whoever sleeps beside the TV wants it to stay off for as long as this file is there.
STAYS_OFF = pathlib.Path(pwd.getpwuid(os.getuid()).pw_dir, "agent-scratch/2026-12-22-jellyfin-native-research/TV-STAYS-OFF")
COLUMNS = ("what", "moment", "middle", "worst", "times", "way")
COUNTS = ("missed", "questions", "inTurn")
FRAME = 1000 / 60
LAUNCH_SECONDS = 120
# The app looks at its lists again two seconds after something was watched.
REFRESH_SECONDS = 3
# When the app closes, the TV goes back to what was on before and loads that. An app opened meanwhile has to share with it.
SETTLE_SECONDS = 20
LONG_ROW = 10
MOST_ROWS = 8

OPENING = ("engine", "line", "first", "platform", "page", "content", "cards", "picture", "questions", "inTurn")
PAGE = ("first", "page", "content", "cards", "picture", "slowest", "questions", "inTurn")
MOVE = ("first", "slowest", "missed")
HOLD = ("slowest", "missed")
START = ("first", "page", "answered", "opened", "moving", "questions", "inTurn")


class Server:
    """A test server, asked in the name of whoever made it."""

    def __init__(self, folder):
        self.state = json.loads((folder / "server.json").read_text())
        self.id = self.ask("/System/Info/Public")["Id"]
        signed_in = self.ask("/Users/AuthenticateByName", {"Username": self.state["username"], "Pw": self.state["password"]})
        self.token = signed_in["AccessToken"]

    token = None

    def ask(self, path, body=None, method=None, **query):
        # Signing in once more on the same device ends what was there, so two at the same time have to be two devices.
        identity = f'MediaBrowser Client="tour", Device="tour", DeviceId="tour-{bridge.PORT}", Version="1"' + (f', Token="{self.token}"' if self.token else "")
        request = urllib.request.Request(
            f"{self.state['url']}{path}?{urllib.parse.urlencode(query)}",
            None if body is None else json.dumps(body).encode(),
            {"Authorization": identity, "Content-Type": "application/json"},
            method=method,
        )
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.loads(response.read() or b"null")


class App:
    def do(self, name, value=""):
        answer = json.loads(bridge.send(name, value))
        if "error" in answer:
            raise RuntimeError(f"{name} {value}: {answer['error']}")
        return answer

    def rest(self):
        """What came of the last thing done, once all of it is there."""
        return self.do("times")


class Notes:
    """Every time that was taken, by what was done."""

    def __init__(self):
        self.times, self.ways = {}, {}

    def add(self, what, answer, moments):
        for moment in moments:
            if moment in answer:
                self.times.setdefault((what, moment), []).append(answer[moment])
        if "method" in answer:
            self.ways[what] = answer["method"] or "not played"

    def rows(self):
        return [
            dict(zip(COLUMNS, (what, moment, round(statistics.median(times), 1), max(times), len(times), self.ways.get(what, ""))))
            for (what, moment), times in self.times.items()
        ]


def write_table(path, rows, about):
    with path.open("w", newline="") as file:
        file.write(f"# {about}\n")
        table = csv.DictWriter(file, COLUMNS, delimiter="\t", lineterminator="\n")
        table.writeheader()
        table.writerows(rows)


def read_table(path):
    with path.open(newline="") as file:
        rows = csv.DictReader((line for line in file if not line.startswith("#")), delimiter="\t")
        return [{**row, "middle": float(row["middle"]), "worst": float(row["worst"])} for row in rows]


def read_about(path):
    """When and where it was written, and how busy this PC was."""
    with path.open() as file:
        return file.readline().strip("# \n")


def judge(before, now):
    """Leaves out what two runs of the same app differ by. The middle has to be worse than the worst was, or the other way round."""
    is_count = now["moment"] in COUNTS
    least = 0 if is_count else max(FRAME, before["middle"] / 10)
    if now["middle"] - before["middle"] > least and now["middle"] > before["worst"]:
        return "more" if is_count else "slower"
    if before["middle"] - now["middle"] > least and before["middle"] > now["worst"]:
        return "fewer" if is_count else "quicker"
    return ""


def compare(before, now):
    """A line for everything that either table has."""
    old, new = ({(row["what"], row["moment"]): row for row in table} for table in (before, now))
    for key in [*new, *(key for key in old if key not in new)]:
        a, b = old.get(key), new.get(key)
        if a and b:
            way = f", {a['way']} before" if a["way"] != b["way"] else ""
            verdict = judge(a, b) + way
        else:
            verdict = "new" if b else "gone"
        yield (*key, *(row[column] if row else "" for row in (a, b) for column in ("middle", "worst")), verdict)


def print_columns(titles, lines):
    lines = [[f"{value:g}" if isinstance(value, float) else str(value) for value in line] for line in (titles, *lines)]
    widths = [max(map(len, column)) for column in zip(*lines)]
    for line in lines:
        print("  ".join(value.ljust(width) if index < 2 or index > 5 else value.rjust(width) for index, (value, width) in enumerate(zip(line, widths))).rstrip())


def print_comparison(before, now, abouts):
    print(*(f"{name} {about}" for name, about in zip(("before:", "now:   "), abouts)), sep="\n")
    print_columns(("what", "moment", "before", "worst", "now", "worst", ""), compare(before, now))


class Tour:
    def __init__(self, server, app, times, launch):
        self.server, self.app, self.times, self.launch = server, app, times, launch
        self.notes = Notes()

    def check(self):
        """Nothing is pressed before this has made sure that it happens on the test server."""
        place = self.app.do("info")
        if place.get("server") != self.server.id:
            sys.exit(f"The app is on another server than {self.server.state['url']}, so it is left alone.")
        self.person = place["person"]
        self.films = self.find_library("movies")
        self.live = self.find_library("livetv")

    def find_library(self, kind):
        views = [view for view in self.server.ask("/UserViews", userId=self.person)["Items"] if view.get("CollectionType") == kind]
        return max(views, key=self.count_films, default=None)

    def count_films(self, view):
        return self.list_films(view, limit=0)["TotalRecordCount"]

    def list_films(self, view, **query):
        return self.server.ask("/Items", userId=self.person, parentId=view["Id"], includeItemTypes="Movie", recursive="true", sortBy="SortName", **query)

    def measure(self, what, moments, name, value=""):
        self.app.do(name, value)
        answer = self.app.rest()
        if not answer["isWhole"]:
            print(f"  {what}: something never came", file=sys.stderr)
        self.notes.add(what, answer, moments)
        return answer

    def go_home(self):
        self.app.do("go", "home")
        return self.app.rest()

    def start_app(self):
        """Returns how the app came up. Its last run may still answer for a moment."""
        last = None
        if is_there():
            last = self.app.do("opening")["process id"]
            self.app.do("leave")
            time.sleep(SETTLE_SECONDS)
        subprocess.Popen(self.launch, shell=True, start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        end = time.monotonic() + LAUNCH_SECONDS
        while time.monotonic() < end:
            try:
                opening = self.app.do("opening")
                if opening["process id"] != last:
                    self.check()
                    return opening
            except urllib.error.HTTPError:
                pass
            time.sleep(1)
        sys.exit("The app did not come up")

    def open(self):
        openings = [self.start_app() for _ in range(self.times)] if self.launch else [self.app.do("opening")]
        for opening in openings:
            self.notes.add("open the app", opening, OPENING)

    def find_long_row(self):
        """How far down the home screen it is, and how many cards it has."""
        found = []
        for _ in range(MOST_ROWS):
            found.append(self.app.do("info").get("rowLength") or 0)
            if found[-1] >= LONG_ROW:
                break
            self.app.do("key", "down")
            self.app.rest()
        return found.index(max(found)), max(found)

    def rows(self):
        self.go_home()
        for _ in range(self.times):
            for what, key in (("along a row", "right"), ("along a row", "left"), ("to another row", "down"), ("to another row", "up")):
                self.measure(what, MOVE, "key", key)
        row, cards = self.find_long_row()
        for _ in range(self.times):
            self.go_home()
            for _ in range(row):
                self.app.do("key", "down")
            self.app.rest()
            self.measure(f"hold right, {cards} cards", HOLD, "hold", f"right {cards}")

    def library(self):
        if not self.films:
            return print("  no films here", file=sys.stderr)
        for film in range(self.times):
            self.go_home()
            self.measure("library", PAGE, "open", self.films["Id"])
            # Another one each time, because the app may keep what it knows about the last.
            for _ in range(film):
                self.app.do("key", "right")
            self.app.rest()
            for what, key in (("film", "select"), ("back to the library", "back"), ("same film again", "select")):
                answer = self.measure(what, PAGE, "key", key)
                if key == "select" and answer["screen"] != "DetailsScreen":
                    raise RuntimeError(f"Expected the page of a film and got {answer['screen']}")
            self.app.do("key", "back")
            self.app.rest()
            self.measure("hold down in the library", HOLD, "hold", "down 30")

    def search(self):
        film = self.list_films(self.films, limit=1)["Items"][0]["Name"] if self.films else "a"
        for _ in range(self.times):
            self.go_home()
            self.measure("search", PAGE, "go", "search")
            self.measure("type in the search", PAGE, "type", film[:3].lower())

    def guide(self):
        if not self.live:
            return print("  no live TV here", file=sys.stderr)
        for _ in range(self.times):
            self.go_home()
            self.measure("guide", PAGE, "open", self.live["Id"])
            for key in ("down", "right", "left", "up"):
                self.measure("along the guide", MOVE, "key", key)
            for direction in ("down", "right"):
                self.measure(f"hold {direction} in the guide", HOLD, "hold", f"{direction} 20")

    def play(self):
        if not self.films:
            return print("  no films here", file=sys.stderr)
        films = [film for film in self.list_films(self.films, limit=50, fields="MediaSources")["Items"] if len(film["MediaSources"]) == 1]
        film = max(films[:10], key=lambda film: film["RunTimeTicks"])
        for what, place in (("play a film", 0), ("continue a film", film["RunTimeTicks"] // 2)):
            try:
                for _ in range(self.times):
                    self.server.ask(f"/UserItems/{film['Id']}/UserData", {"PlaybackPositionTicks": place, "Played": False}, userId=self.person)
                    time.sleep(REFRESH_SECONDS)
                    self.go_home()
                    self.app.do("open", film["Id"])
                    self.app.rest()
                    self.start(what, film, "key", "select")
                    self.stop()
            finally:
                self.forget(film)

    def forget(self, film):
        """The server has what it knew about the film before."""
        if "LastPlayedDate" not in film["UserData"]:
            # Only this takes the date away again.
            self.server.ask(f"/UserPlayedItems/{film['Id']}", method="DELETE", userId=self.person)
        self.server.ask(f"/UserItems/{film['Id']}/UserData", film["UserData"], userId=self.person)

    def start(self, what, item, name, value):
        answer = self.measure(what, START, name, value)
        if answer.get("playing") != item["Id"]:
            raise RuntimeError(f"{item['Name']} did not start")

    def stop(self):
        self.app.do("key", "stop")
        self.app.rest()
        time.sleep(REFRESH_SECONDS)

    def channels(self):
        channels = self.live and self.server.ask("/LiveTv/Channels", userId=self.person, limit=1)["Items"]
        if not channels:
            return print("  no channels here", file=sys.stderr)
        for _ in range(self.times):
            self.go_home()
            self.start("channel", channels[0], "open", channels[0]["Id"])
            self.measure("next channel", START, "key", "channelup")
            self.stop()


PARTS = [Tour.open, Tour.rows, Tour.library, Tour.search, Tour.guide, Tour.play, Tour.channels]


def is_there():
    """Whether an app follows the bridge."""
    try:
        json.loads(bridge.send("info"))
        return True
    except urllib.error.HTTPError:
        return False


def check_target(stays_off=STAYS_OFF):
    """The bridge was told whom it serves. One that does not say is taken to serve a TV."""
    try:
        answer = bridge.ask("target", {})
    except urllib.error.URLError as error:
        sys.exit(f"Start bridge.py serve first: {error.reason}")
    address = json.loads(answer)["address"] if answer else None
    if address != bridge.THIS_PC and stays_off.exists():
        sys.exit(f"The TV has to stay off. {stays_off.read_text().strip()}")
    return address


def run(options):
    before = options.against and (read_table(options.against), read_about(options.against))
    target = check_target()
    tour = Tour(Server(options.server), App(), options.times, options.launch)
    if options.launch and not is_there():
        tour.start_app()
    else:
        tour.check()
    about = f"{time.strftime('%Y-%m-%d %H:%M')}, {target}, load of this PC {os.getloadavg()[0]:.0f} at the start"
    try:
        for part in PARTS:
            if not options.only or part.__name__ in options.only:
                print(part.__name__, file=sys.stderr)
                part(tour)
    finally:
        write_table(options.table, tour.notes.rows(), about)
    if before:
        return print_comparison(before[0], read_table(options.table), (before[1], about))
    print_columns(COLUMNS, [[row[column] for column in COLUMNS] for row in tour.notes.rows()])


def compare_tables(options):
    tables = (options.before, options.now)
    print_comparison(*map(read_table, tables), [read_about(table) for table in tables])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(required=True)
    names = {part.__name__ for part in PARTS}
    runs = commands.add_parser("run")
    runs.add_argument("server", type=pathlib.Path)
    runs.add_argument("table", type=pathlib.Path)
    runs.add_argument("--times", type=int, default=5)
    runs.add_argument("--only", type=lambda text: set(text.split(",")))
    runs.add_argument("--against", type=pathlib.Path)
    runs.add_argument("--launch")
    runs.set_defaults(do=run)
    comparison = commands.add_parser("compare")
    comparison.add_argument("before", type=pathlib.Path)
    comparison.add_argument("now", type=pathlib.Path)
    comparison.set_defaults(do=compare_tables)
    options = parser.parse_args()
    if unknown := (getattr(options, "only", None) or set()) - names:
        parser.error(f"There is no part {', '.join(sorted(unknown))}")
    options.do(options)


if __name__ == "__main__":
    main()
