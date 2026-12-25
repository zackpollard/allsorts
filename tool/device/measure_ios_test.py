#!/usr/bin/env python3
"""Checks which films measure_ios.py picks, that it only begins when nobody uses the device, and that it leaves it alone at once when
somebody does. Needs no device."""
import argparse, contextlib, json, os, pathlib, signal, sys, tempfile, threading, time, unittest, urllib.error
from unittest import mock

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import measure_ios as measure

DEVICE = {
    "kind": "iPad", "system": "iPadOS 26.6", "isSilent": True, "volume": 0.4, "othersPlay": True, "heat": "nominal", "savesPower": False,
    "battery": 80, "memoryMb": 200, "memoryLeftMb": 3000, "screenRate": 120, "headroom": 1, "mostHeadroom": 16, "isApart": True,
}
FREE = {"state": "resumed", "isBusy": False}


def new_film(name, codec="hevc", colours="HDR10", container="mp4", tag="hvc1", rate=1, seconds=60, subtitles=()):
    video = {"Type": "Video", "Index": 0, "Codec": codec, "VideoRangeType": colours, "CodecTag": tag, "BitRate": rate}
    texts = [{"Type": "Subtitle", "Index": index, "Codec": kind} for index, kind in enumerate(subtitles, 1)]
    return {"Id": name, "Name": name, "RunTimeTicks": seconds * 10**7, "MediaSources": [{"Container": container, "MediaStreams": [video, *texts]}]}


def new_round(folder=pathlib.Path("."), parts=(), **commands):
    sut = measure.Round(folder, [], None, commands, parts)
    sut.app = mock.Mock()
    sut.say = lambda line: None
    return sut


class Films(unittest.TestCase):
    def choose(self, *films):
        return [film["Name"] for film, _ in measure.choose_films(films)]

    def test_takes_each_kind_as_a_file_and_as_something_to_wrap(self):
        self.assertEqual(
            self.choose(new_film("wrapped", container="mkv", tag=None), new_film("file"), new_film("plain", codec="h264", colours="SDR", tag="avc1")),
            ["plain", "file", "wrapped"],
        )

    def test_takes_the_one_with_the_most_data(self):
        self.assertEqual(self.choose(new_film("small", rate=1), new_film("large", rate=9), new_film("middle", rate=5)), ["large"])

    def test_leaves_out_what_shows_nothing_new(self):
        self.assertEqual(self.choose(new_film("odd name", tag="hev1"), new_film("short", seconds=3), new_film("rare", codec="mpeg4", colours="SDR")), [])

    def test_finds_a_film_for_each_kind_of_subtitles(self):
        found = measure.find_subtitles([new_film("a", subtitles=("dvbsub", "subrip")), new_film("b", subtitles=("subrip", "ass"))])

        self.assertEqual({kind: (film["Name"], index) for kind, (film, index) in found.items()}, {"subrip": ("a", 2), "ass": ("b", 2)})


class Throws(unittest.TestCase):
    def test_tells_the_usual_speed_and_the_worst_that_happened(self):
        slow = {"frames": 60, "gap50": "16.7", "gap99": "40.0", "dropped": 3, "build95": "4.0", "raster95": "9.0"}
        quick = {"frames": 120, "gap50": "8.3", "gap99": "9.0", "dropped": 0, "build95": "2.0", "raster95": "3.0"}

        found = measure.sum_up_throws([quick, slow, quick, {"frames": 1}])

        self.assertEqual(list(found.values()), [120, 40.0, 3, 300, 4.0, 9.0])

    def test_says_when_nothing_moved(self):
        self.assertEqual(measure.sum_up_throws([{"frames": 1}]), {"pictures a second": "it did not move"})


class Noticing(unittest.TestCase):
    def test_knows_what_somebody_did_from_what_it_did_itself(self):
        for news, is_expected, reason in (
            ([], False, None),
            (["resumed"], False, None),
            (["touched the screen"], False, "Somebody touched the screen"),
            (["inactive", "hidden"], False, "The app went out of sight"),
            (["inactive", "hidden", "paused", "inactive", "resumed"], True, None),
            (["hidden", "pressed Escape"], True, "Somebody pressed Escape"),
            (["opened the app", "resumed"], True, "Somebody opened the app"),
        ):
            with self.subTest(news=news, is_expected=is_expected):
                sut = measure.Hands(lambda: None)
                sut.is_expected = is_expected

                self.assertEqual(sut.judge(news), reason)

    def test_ends_whatever_goes_on(self):
        for answer, reason in ((["touched the screen"], "Somebody touched"), (OSError("gone"), "The bridge no longer says")):
            with self.subTest(reason), self.assertRaisesRegex(measure.InUse, reason):
                sut = measure.Hands(lambda: None)
                sut.ask = mock.Mock(side_effect=[[], answer])
                with mock.patch.object(measure, "LOOK_SECONDS", 0.01), sut.watching():
                    time.sleep(10)

        self.assertEqual(threading.active_count(), 1)
        self.assertEqual(signal.getsignal(signal.SIGUSR1), signal.SIG_DFL)

    def test_goes_on_while_nobody_is_there(self):
        sut = measure.Hands(lambda: None)
        sut.ask = lambda: []
        with mock.patch.object(measure, "LOOK_SECONDS", 0.01), sut.watching():
            time.sleep(0.05)

        self.assertIsNone(sut.reason)


class Beginning(unittest.TestCase):
    def wait(self, used, states=()):
        """Returns how many seconds it waited, with what somebody did in each of the first ones."""
        sut, waited = new_round(), []
        used, states = iter(used), iter(states)
        sut.hands.ask = lambda: next(used, [])
        sut.app.do = lambda name, value="": {**FREE, **next(states, {})} if name == "info" else DEVICE
        with mock.patch.object(measure.tour, "is_there", side_effect=[False, True]), mock.patch.object(time, "sleep", waited.append):
            sut.wait_for_app()
        return sum(waited)

    def test_waits_until_the_device_was_put_down(self):
        self.assertEqual(self.wait([]), measure.STILL_SECONDS)
        self.assertEqual(self.wait([[], [], ["touched the screen"]]), measure.STILL_SECONDS + 3)
        self.assertEqual(self.wait([], [{}, {"state": "inactive"}]), measure.STILL_SECONDS + 2)

    def test_waits_for_whoever_watches_or_reads_without_touching_it(self):
        for busy in ({"isBusy": True}, {"isBusy": None}):
            with self.subTest(busy):
                self.assertEqual(self.wait([], [busy] * 100), measure.STILL_SECONDS + 100)

    def test_waits_for_an_app_that_is_still_opening(self):
        sut = new_round()
        sut.hands.ask = lambda: []
        sut.app.do.side_effect = [OSError("still opening"), DEVICE, RuntimeError("no page yet"), *[DEVICE, FREE] * measure.STILL_SECONDS]
        with mock.patch.object(measure.tour, "is_there", return_value=True), mock.patch.object(time, "sleep") as waited:
            sut.wait_for_app()

        self.assertEqual(waited.call_count, measure.STILL_SECONDS + 2)

    def test_gives_up_when_nobody_opens_it(self):
        with mock.patch.object(measure.tour, "is_there", return_value=False), mock.patch.object(measure, "WAIT_SECONDS", -1):
            with self.assertRaisesRegex(RuntimeError, "did not come"):
                new_round().wait_for_app()

    def test_leaves_alone_a_build_that_could_be_heard_or_has_no_place_apart(self):
        for facts, reason in (({**DEVICE, "isSilent": False}, "could be heard"), ({}, "could be heard"), ({"isSilent": True}, "too old")):
            sut = new_round()
            sut.app.do.return_value = facts
            with self.subTest(facts=facts), self.assertRaisesRegex(SystemExit, reason):
                sut.is_left_alone()


class Apart(unittest.TestCase):
    """Whoever is signed in on the device stays that, and their server hears nothing of this."""

    def setUp(self):
        self.folder = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(mock.patch.object(measure, "LOOK_SECONDS", 0))
        self.signin = self.enterContext(mock.patch.object(measure.bridge, "signin", return_value="{}"))
        self.is_apart = False
        self.done = []

    def new_round(self, does_start_work=True, **commands):
        def do(name, value=""):
            self.done.append(name)
            return {"device": {**DEVICE, "isApart": self.is_apart}, "info": {**FREE, "server": "theirs"}}.get(name, {})

        def order(name):
            self.done.append(name)
            self.is_apart = does_start_work

        sut = new_round(self.folder, **commands)
        sut.app.do, sut.order = do, order
        return sut

    def test_opens_the_app_in_a_place_of_its_own_first(self):
        self.new_round(start="x").go_apart()

        self.assertEqual(self.done, ["device", "start", "opening", "device", "awake", "info"])

    def test_stays_where_nobody_else_is(self):
        self.is_apart = True

        self.new_round().go_apart()

        self.assertNotIn("start", self.done)

    def test_does_nothing_without_such_a_place(self):
        for commands, error, reason in (({}, RuntimeError, "needs --start"), ({"start": "x", "does_start_work": False}, measure.InUse, "without -apart")):
            with self.subTest(reason), self.assertRaisesRegex(error, reason):
                self.new_round(**commands).go_apart()

        self.assertNotIn("awake", self.done)

    def test_ends_when_nothing_is_heard_of_the_app(self):
        """Somebody may have touched it while the line was gone. Then it has closed, and this never heard why."""
        sut = self.new_round()
        sut.app.do = mock.Mock(side_effect=urllib.error.URLError("no answer"))

        for go_on in (sut.check_here, lambda: sut.attempt("music", lambda: None)):
            with self.assertRaisesRegex(measure.InUse, "no longer answers"):
                go_on()

    def test_signs_in_nowhere_else(self):
        sut = self.new_round()
        sut.servers = [(self.folder, mock.Mock(id="ours"))]

        with self.assertRaisesRegex(measure.InUse, "without -apart"):
            sut.enter(0)

        self.signin.assert_not_called()

    def test_only_closes_what_it_opened(self):
        for self.is_apart, closed in ((True, ["device", "leave"]), (False, ["device"])):
            self.done.clear()
            pretended = self.new_round().app.do
            with self.subTest(closed=closed), mock.patch.object(measure.tour.App, "do", lambda _, *command: pretended(*command)):
                measure.App(measure.Hands(None)).close()

                self.assertEqual(self.done, closed)


class OutOfSight(unittest.TestCase):
    def setUp(self):
        self.enterContext(mock.patch.object(measure, "LOOK_SECONDS", 0))
        self.sut = new_round(front="come back")
        self.done = []
        self.sut.order = self.done.append
        self.sut.app.do = lambda name, value="": self.done.append(name) or {"state": "resumed" if self.done[-2:] == ["front", "info"] else "hidden"}

    def test_comes_back_after_that(self):
        with self.sut.hidden():
            self.assertTrue(self.sut.hands.is_expected)
            self.done.append("away")

        self.assertEqual(self.done, ["hide", "info", "away", "front", "info"])
        self.assertFalse(self.sut.hands.is_expected)

    def test_does_not_leave_without_a_way_back(self):
        for part, commands in (("start", {}), ("music", {"start": "x"})):
            sut = new_round(**commands)
            with self.subTest(part), self.assertRaisesRegex(RuntimeError, "needs --"):
                sut.start() if part == "start" else sut.hidden().__enter__()
            sut.app.do.assert_not_called()

    def test_says_when_a_command_failed(self):
        with self.assertRaisesRegex(RuntimeError, "--start: it is locked"):
            new_round(start="echo it is locked >&2; exit 1").order("start")

    def test_says_when_music_stopped_there(self):
        self.sut.app.do = mock.Mock(side_effect=urllib.error.URLError("no answer"))

        [line] = self.sut.listen()

        self.assertIn("nothing was heard of the app any more", line)

    def test_counts_the_songs(self):
        songs = iter(["a", "a", "b"])
        now = [0]
        self.sut.app.do = lambda name: {"playing": next(songs), "phase": "playing", "position": 4000}
        with mock.patch.multiple(time, monotonic=lambda: now[0], sleep=lambda _: now.append(now.pop() + measure.HIDDEN_SECONDS / 2.5)):
            [line] = self.sut.listen()

        self.assertIn("playing, in song 2, 4 s from its beginning", line)


class Ending(unittest.TestCase):
    """The whole of it, with an app that only says what it is told here."""

    def setUp(self):
        self.folder = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(contextlib.redirect_stdout(None))
        self.done = []

    def run_round(self, used=(), **parts):
        news = iter([[]] * measure.STILL_SECONDS + list(used))

        def do(_, name, value=""):
            self.done.append(name)
            return {"device": DEVICE, "info": {**FREE, "keptPicturesMb": 3}}.get(name, {})

        listening = mock.Mock()
        with (
            mock.patch.multiple(measure.Round, **parts), mock.patch.object(measure.tour.App, "do", do), mock.patch.object(measure.tour, "is_there", lambda: True),
            mock.patch.object(measure.Hands, "ask", lambda _: next(news, [])), mock.patch.object(measure.bridge, "listen", lambda *_: listening),
            mock.patch.multiple(measure, LOOK_SECONDS=0.01, time=mock.Mock(monotonic=time.monotonic, sleep=lambda seconds: time.sleep(min(seconds, 0.01)))),
        ):
            try:
                measure.run(argparse.Namespace(folder=self.folder, servers=[], library=None, start=None, front=None, only=set(parts)))
                said = None
            except SystemExit as end:
                said = end.code
        listening.terminate.assert_called()
        return said, (self.folder / "table.md").read_text()

    def test_closes_the_app_and_says_how_the_device_was_left(self):
        said, table = self.run_round(films=lambda _: None)

        self.assertIsNone(said)
        self.assertEqual(self.done[-1], "leave")
        self.assertIn("# iPad, iPadOS 26.6, 120 pictures a second", table)
        self.assertIn("Its volume: 0.40 before, 0.40 after\n- Another app played: yes before, yes after", table)
        self.assertIn("| films | nominal | 80 | 200 | 3000 | 3 |", table)

    def test_stops_at_once_when_somebody_touches_it(self):
        def play(_):
            self.done.append("play")
            for _ in range(1000):
                time.sleep(0.01)

        said, table = self.run_round(used=[["touched the screen"]], films=play, away=lambda _: self.done.append("away"))

        self.assertEqual(said, "Somebody touched the screen. So this ends here.")
        self.assertEqual(self.done[-3:], ["play", "device", "leave"])
        self.assertIn("## Broken off\n- Somebody touched the screen\n- Not done, or not to its end: films, away", table)

    def test_goes_on_after_a_part_that_went_wrong(self):
        def fail(_):
            raise RuntimeError("no channel")

        with contextlib.redirect_stderr(None):
            said, table = self.run_round(live=fail, away=lambda _: self.done.append("away"))

        self.assertIsNone(said)
        self.assertIn("away", self.done)
        self.assertIn("- live: no channel", table)

    def test_draws_all_it_found(self):
        sut = new_round()
        sut.first = sut.last = DEVICE
        sut.notes.add("film", {"page": 20.0, "slowest": 9.0}, ("page", "slowest"))
        for name in ("throws", "films_seen", "jumps_seen", "subtitles_seen", "channels_seen", "recording_seen", "away_seen", "warmth"):
            setattr(sut, name, [{"what": name}])
        sut.music_seen = ["In front again: playing."]

        table = sut.sum_up()

        self.assertEqual(table.count("\n## "), 12)
        self.assertIn("| film |  | 20 (20) |  |  |  | 9 (9) |", table)


class Server:
    """What a test server says to the parts that are tried below, until it fails with [error]."""

    id, state = "ours", {"url": "http://here"}

    def __init__(self, hear):
        self.hear, self.error = hear, None

    def ask(self, path, body=None, method=None, **query):
        self.hear(f"{method or ('GET' if body is None else 'POST')} {path}")
        if self.error:
            raise self.error
        films = [{**film, "UserData": {}} for film in (new_film("file"), new_film("wrapped", container="mkv"))]
        return {
            "/UserViews": {"Items": [{"Id": "library", "CollectionType": "movies"}]},
            "/Items": {"Items": films, "TotalRecordCount": len(films)},
            "/Items/file": {"UserData": {"PlaybackPositionTicks": 0}},
            "/LiveTv/Channels": {"Items": [{"Id": "channel", "Number": "1", "Name": "One"}]},
            "/LiveTv/Programs": {"Items": [{"Id": "show", "EndDate": "9"}]},
            "/LiveTv/Timers/Defaults": {"ProgramId": "show"},
            "/LiveTv/Timers": {"Items": [{"Id": "timer", "ProgramId": "show"}]},
            "/LiveTv/Recordings": {"Items": [{"Id": "recording", "TimerId": "timer"}]},
            "/Sessions": [],
        }.get(path)


class LastWord(unittest.TestCase):
    """The round with its real parts, an app, a server and a Mac that only pretend, and somebody who touches the screen."""

    def setUp(self):
        self.enterContext(contextlib.redirect_stdout(None))
        self.enterContext(contextlib.redirect_stderr(None))
        self.enterContext(mock.patch.multiple(measure, LOOK_SECONDS=0.01, HIDDEN_SECONDS=0.05))

    def hear(self, what):
        """Whatever comes to the app, to the server or to the Mac."""
        self.heard.append(what)
        if what == self.touched_at and self.heard.count(what) == 1:
            self.news.append("touched the screen")
            self.server.error = self.error
            if threading.current_thread() is threading.main_thread():
                # Whatever it is that goes on at that moment, it takes a while.
                time.sleep(0.2)

    def look(self):
        """What the app says of whoever uses it. The Mac only leaves lines in a file."""
        done = self.orders.read_text().split() if self.orders.exists() else []
        for name in done[self.done:]:
            self.done += 1
            self.is_hidden = False
            self.hear(name)
        news, self.news = self.news, []
        return news

    def do(self, name, value=""):
        self.hear(f"{name} {value}".strip())
        if self.is_deaf and self.touched_at in self.heard:
            raise TimeoutError("no answer")
        if name == "open":
            self.page, self.playing = value, value if value in ("channel", "recording") else None
        elif name == "key":
            self.playing = {"select": self.page, "stop": None}.get(value, self.playing)
        elif name in ("hide", "leave"):
            self.is_hidden = True
        playing = {"playing": self.playing, "phase": "playing", "method": "DirectPlay", "position": 1000} if self.playing else {}
        now = {**FREE, "server": "ours", "person": "tester", "keptPicturesMb": 3, "state": "hidden" if self.is_hidden else "resumed", **playing}
        return {
            "device": DEVICE, "opening": {"process id": self.done, "page": 1}, "jump": {"tookMs": 1, **playing},
            "picture": {"decoder": "graphicsChip", "dropped": 0, "isConverted": False, **playing},
        }.get(name, now)

    def touch(self, at, *parts, error=None, is_deaf=False):
        """Runs these parts, and somebody touches the app as soon as that came. Returns everything that came after it."""
        self.touched_at, self.error, self.server, self.is_deaf = at, error, Server(self.hear), is_deaf
        self.heard, self.news, self.page, self.playing, self.is_hidden, self.done = [], [], None, None, False, 0
        quick = mock.Mock(wraps=time, sleep=lambda seconds: time.sleep(min(seconds, 0.01)))
        with (
            tempfile.TemporaryDirectory() as folder, mock.patch.object(measure.tour, "Server", lambda _: self.server),
            mock.patch.object(measure.tour.App, "do", self.do), mock.patch.object(measure.tour, "is_there", lambda: True),
            mock.patch.object(measure.Hands, "ask", lambda _: self.look()), mock.patch.object(measure.bridge, "listen"),
            mock.patch.object(measure, "time", quick), mock.patch.object(measure.measure_android, "time", quick),
        ):
            folder = pathlib.Path(folder)
            self.orders = folder / "orders"
            orders = {name: f"echo {name} >>{self.orders}; sleep 0.2" for name in ("start", "front")}
            with self.assertRaises(SystemExit) as end:
                measure.run(argparse.Namespace(folder=folder, servers=[folder], library=None, only=set(parts), **orders))
            self.table = (folder / "table.md").read_text()
        self.assertEqual(end.exception.code, "Somebody touched the screen. So this ends here.")
        self.assertIn(f"Not done, or not to its end: {', '.join(parts)}", self.table)
        return self.heard[self.heard.index(at) + 1:]

    def is_for_server(self, what):
        return what.split()[0] in ("GET", "POST", "DELETE")

    def test_nothing_comes_after_a_touch_whatever_the_server_does(self):
        for at, *parts in (("picture", "films", "live"), ("jump 5", "live", "away"), ("GET /Sessions", "away")):
            for error in (None, TimeoutError("timed out"), urllib.error.HTTPError("http://here", 500, "Broken", {}, None)):
                with self.subTest(at=at, error=error):
                    after = self.touch(at, *parts, error=error)

                    self.assertEqual([what for what in after if not self.is_for_server(what)], ["device", "leave apart"])

    def test_closes_the_app_before_it_tidies_up(self):
        film, recording = ["DELETE /UserPlayedItems/file", "POST /UserItems/file/UserData"], ["GET /LiveTv/Recordings", "DELETE /LiveTv/Timers/timer", "DELETE /Items/recording"]
        for at, part, tidied in (
            ("picture", "films", film), ("key stop", "films", film), ("DELETE /UserPlayedItems/file", "films", film[1:]),
            ("jump 5", "live", recording), ("open channel", "live", recording), ("DELETE /LiveTv/Timers/timer", "live", recording[2:]),
            ("POST /LiveTv/Timers", "live", ["GET /LiveTv/Timers", *recording]),
        ):
            with self.subTest(at):
                self.assertEqual(self.touch(at, part), ["device", "leave apart", *tidied])

    def test_closes_what_the_mac_still_opens(self):
        for name, part in (("start", "start"), ("front", "away")):
            with self.subTest(name):
                after = self.touch(name, part)

                self.assertEqual([what for what in after if not self.is_for_server(what)], ["device", "leave apart"] * 2)

    def test_tidies_up_after_an_app_that_no_longer_answers(self):
        after = self.touch("jump 5", "live", "away", is_deaf=True)

        self.assertEqual(after, ["device", "GET /LiveTv/Recordings", "DELETE /LiveTv/Timers/timer", "DELETE /Items/recording"])

    def test_says_what_may_be_left_on_the_server(self):
        self.touch("picture", "films", error=TimeoutError("timed out"))

        self.assertIn("- something may be left on the test server: timed out", self.table)


if __name__ == "__main__":
    unittest.main()
