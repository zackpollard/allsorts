#!/usr/bin/env python3
"""Checks how the tour sums up and compares, when it refuses to press anything, and what the bridge takes. Needs no app and no
server."""
import contextlib, http.client, io, json, pathlib, re, sys, tempfile, threading, types, unittest
from unittest import mock

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import bridge, tour


def new_row(moment="first", middle=100.0, worst=150.0, what="film", way=""):
    return {"what": what, "moment": moment, "middle": middle, "worst": worst, "times": 5, "way": way}


class FakeApp:
    """Says it is on `server`, and remembers what it was told."""

    def __init__(self, server):
        self.server, self.told = server, []

    def do(self, name, value=""):
        self.told.append(name)
        return {"server": self.server, "person": "someone"}


class Summary(unittest.TestCase):
    def test_gives_the_middle_and_the_worst(self):
        notes = tour.Notes()
        for first in (30.0, 10.0, 200.0):
            notes.add("film", {"first": first, "slowest": 5.0}, ("first", "page"))

        self.assertEqual(notes.rows(), [{"what": "film", "moment": "first", "middle": 30.0, "worst": 200.0, "times": 3, "way": ""}])

    def test_says_how_it_was_played(self):
        notes = tour.Notes()
        notes.add("play a film", {"moving": 1.0, "method": "DirectPlay"}, tour.START)
        notes.add("channel", {"moving": 1.0, "method": None}, tour.START)

        self.assertEqual([row["way"] for row in notes.rows()], ["DirectPlay", "not played"])

    def test_table_reads_as_it_was_written(self):
        with tempfile.TemporaryDirectory() as folder:
            path = pathlib.Path(folder, "table.tsv")
            tour.write_table(path, [new_row(way="DirectPlay")], "today")

            self.assertEqual(tour.read_table(path), [{**new_row(way="DirectPlay"), "times": "5"}])
            self.assertEqual(tour.read_about(path), "today")


class Comparison(unittest.TestCase):
    def test_leaves_out_what_two_runs_of_the_same_app_differ_by(self):
        for moment, before, now, verdict in (
            ("first", (20.0, 21.0), (36.0, 37.0), ""),
            ("first", (20.0, 21.0), (40.0, 41.0), "slower"),
            ("first", (20.0, 50.0), (40.0, 41.0), ""),
            ("first", (1000.0, 1010.0), (1090.0, 1095.0), ""),
            ("first", (1000.0, 1010.0), (1200.0, 1210.0), "slower"),
            ("first", (1000.0, 1010.0), (800.0, 810.0), "quicker"),
            ("first", (1000.0, 1010.0), (800.0, 1005.0), ""),
            ("questions", (5.0, 5.0), (5.0, 5.0), ""),
            ("questions", (5.0, 5.0), (6.0, 6.0), "more"),
            ("missed", (5.0, 6.0), (4.0, 4.0), "fewer"),
            ("missed", (5.0, 6.0), (4.0, 7.0), ""),
        ):
            with self.subTest(moment=moment, before=before, now=now):
                self.assertEqual(tour.judge(new_row(moment, *before), new_row(moment, *now)), verdict)

    def test_tells_of_what_only_one_table_has(self):
        lines = list(tour.compare([new_row(what="gone page")], [new_row(what="new page")]))

        self.assertEqual(lines, [("new page", "first", "", "", 100.0, 150.0, "new"), ("gone page", "first", 100.0, 150.0, "", "", "gone")])

    def test_tells_when_it_was_played_in_another_way(self):
        [line] = tour.compare([new_row(way="DirectPlay")], [new_row(middle=900.0, way="Transcode")])

        self.assertEqual(line[-1], "slower, DirectPlay before")


class Refusal(unittest.TestCase):
    def setUp(self):
        self.ask = bridge.ask
        self.addCleanup(setattr, bridge, "ask", self.ask)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.note = pathlib.Path(folder.name, "stays-off")
        self.note.write_text("Someone sleeps")

    def serve(self, answer):
        bridge.ask = lambda path, question: answer

    def test_leaves_the_tv_off(self):
        # A bridge from before it could tell says nothing.
        for answer in ('{"address": "192.0.2.7"}', ""):
            with self.subTest(answer=answer), self.assertRaisesRegex(SystemExit, "Someone sleeps"):
                self.serve(answer)
                tour.check_target(self.note)

    def test_goes_to_this_pc_at_any_time(self):
        self.serve('{"address": "127.0.0.1"}')

        self.assertEqual(tour.check_target(self.note), "127.0.0.1")

    def test_goes_to_the_tv_when_nobody_sleeps(self):
        self.serve('{"address": "192.0.2.7"}')
        self.note.unlink()

        self.assertEqual(tour.check_target(self.note), "192.0.2.7")

    def test_presses_nothing_on_another_server(self):
        server = types.SimpleNamespace(id="test", state={"url": "http://test.invalid"})
        for id in ("home", None):
            app = FakeApp(id)
            with self.subTest(id=id), self.assertRaisesRegex(SystemExit, "left alone"):
                tour.Tour(server, app, times=1, launch=None).check()
            self.assertEqual(app.told, ["info"])


class SigningIn(unittest.TestCase):
    def test_is_another_device_for_each_bridge(self):
        folder = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        (folder / "server.json").write_text(json.dumps({"url": "http://test.invalid", "username": "someone", "password": "secret"}))
        asked = []

        def answer(request, timeout):
            asked.append(request.get_header("Authorization"))
            return io.BytesIO(b'{"Id": "test", "AccessToken": "token"}')

        for port in (8791, 8792):
            with mock.patch.object(bridge, "PORT", port), mock.patch.object(tour.urllib.request, "urlopen", answer):
                tour.Server(folder)

        self.assertEqual(['DeviceId="tour-8791"' in one for one in asked], [True, True, False, False])
        self.assertEqual(['DeviceId="tour-8792"' in one for one in asked], [False, False, True, True])


class Restoring(unittest.TestCase):
    def test_takes_away_the_date_of_a_film_that_was_never_played(self):
        for data, methods in (({"PlayCount": 0}, ["DELETE", None]), ({"PlayCount": 1, "LastPlayedDate": "2026"}, [None])):
            asked = []
            server = types.SimpleNamespace(ask=lambda path, body=None, method=None, userId=None: asked.append((method, body)))
            place = tour.Tour(server, FakeApp("test"), times=1, launch=None)
            place.person = "someone"
            with self.subTest(data=data):
                place.forget({"Id": "film", "UserData": data})
                self.assertEqual([method for method, _ in asked], methods)
                self.assertEqual(asked[-1][1], data)


class Waiting(unittest.TestCase):
    def test_leaves_out_commands_that_nobody_waits_for(self):
        handler = types.SimpleNamespace(commands=bridge.queue.Queue(), answers={2: None})
        for id in (1, 2):
            handler.commands.put({"id": id})

        self.assertEqual(bridge.Bridge.next_command(handler), {"id": 2})


class Serving(unittest.TestCase):
    """A bridge that listens on this PC, asked from two of its addresses."""

    HERE, ELSEWHERE = "127.0.0.1", "127.0.0.2"

    def setUp(self):
        self.enterContext(mock.patch.multiple(bridge, POLL_SECONDS=0, THIS_PC=self.HERE))
        self.enterContext(mock.patch.multiple(bridge.Bridge, tv=bridge.FIRST, used=bridge.queue.SimpleQueue()))
        self.server = bridge.http.server.ThreadingHTTPServer(("0.0.0.0", 0), bridge.Bridge)
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        threading.Thread(target=self.server.serve_forever).start()

    def ask(self, source, method, path, body=b""):
        connection = http.client.HTTPConnection(self.HERE, self.server.server_port, source_address=(source, 0), timeout=10)
        with contextlib.closing(connection):
            connection.request(method, path, body)
            answer = connection.getresponse()
            return answer.status, answer.read()

    def test_belongs_to_the_first_device_that_asks_what_to_do(self):
        self.assertEqual(self.ask(self.ELSEWHERE, "POST", "/log", b"hello")[0], 403)
        self.assertEqual(self.ask(self.ELSEWHERE, "GET", "/next")[0], 204)

        self.assertEqual(json.loads(self.ask(self.HERE, "POST", "/target")[1]), {"address": self.ELSEWHERE})
        self.assertEqual(self.ask("127.0.0.3", "GET", "/next")[0], 403)

    def test_tells_once_what_somebody_did(self):
        self.ask(self.ELSEWHERE, "GET", "/next")
        for what in ("touched the screen", "hidden"):
            self.ask(self.ELSEWHERE, "POST", "/use", what.encode())

        self.assertEqual([json.loads(self.ask(self.HERE, "POST", "/used")[1]) for _ in range(2)], [["touched the screen", "hidden"], []])


class Listening(unittest.TestCase):
    def test_leaves_the_device_of_another_bridge_alone(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(bridge.subprocess, "Popen") as begun, bridge.socket.create_server(("0.0.0.0", 0)) as other:
            with mock.patch.object(bridge, "PORT", other.getsockname()[1]), self.assertRaisesRegex(SystemExit, "Something else listens"):
                bridge.listen(bridge.FIRST, pathlib.Path(folder))

        begun.assert_not_called()


class Commands(unittest.TestCase):
    def test_the_bridge_takes_each_that_it_explains(self):
        explained = set(re.findall(r"^  bridge\.py (\w+)", bridge.__doc__, re.M)) - {"serve"}
        self.assertIn("key", explained)

        for command in explained:
            with self.subTest(command), contextlib.redirect_stdout(io.StringIO()) as said:
                with mock.patch.object(sys, "argv", ["bridge.py", command, "right"]), mock.patch.multiple(bridge, send=lambda *_: "done", ask=lambda *_: "done", signin=lambda *_: "done"):
                    bridge.main()

                self.assertEqual(said.getvalue(), "done\n")


if __name__ == "__main__":
    unittest.main()
