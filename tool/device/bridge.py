#!/usr/bin/env python3
"""Drives a development build on the TV from this PC.

  bridge.py serve <tv address> <folder for logs and screenshots>
                                     "first" instead of the address is the first device that asks what to do
  bridge.py key down down select     press keys: up down left right select back playpause play pause stop
                                     forward rewind next previous channelup channeldown
  bridge.py hold right 30            hold a key for that many repeats
  bridge.py type "some text"         type on the on-screen keyboard
  bridge.py shot home                take a screenshot (video itself cannot be captured)
  bridge.py frames                   frame timing since the last command that did something on the screen
  bridge.py texts                    every text in sight
  bridge.py heard                    the keys of a remote that reached the app since this was last asked. None that came from here
  bridge.py read /proc/loadavg       a file of the TV that the app may read
  bridge.py info                     memory, pictures kept in it, focus, whether the app is on screen, where it is, what plays, and
                                     whether somebody may be busy with it without touching it
  bridge.py open <item id>           open the page of an item or a library, as if its card was pressed
  bridge.py go home                  go to home, search, discover or settings
  bridge.py signin <folder> [name]   someone on the test server whose server.json is in this folder, by default whoever made it.
                                     Everyone else who is signed in is removed. Not on a real iPhone or iPad, where that
                                     may be its owner: there it only does so when the app was opened with -apart
  bridge.py drag 50 80 50 20 150     a finger from one place to another, in hundredths of the screen across and down, in that many
                                     milliseconds. It lets go there, so whatever is under it flies on
  bridge.py jump 90                  goes to that second of what plays, or to "live", and says how long that took
  bridge.py subtitle 3               shows the subtitles of that number, and none without one. After that, info says how
                                     many milliseconds it took until the first of them was there, as firstLineMs
  bridge.py picture                  what the screen shows of a video, and who decodes it
  bridge.py device                   its heat, its memory, how bright its screen can get and how loud it is. Only iPhones and iPads
  bridge.py awake 60                 leaves the screen on for that many seconds
  bridge.py hide                     as if somebody had left the app. Only on iPhones and iPads
  bridge.py used                     what somebody did with the app since this was last asked, also that they opened it, and when it
                                     went out of sight
  bridge.py times                    how long the last key, hold, text, open or go took to show its effect, and
                                     everything that came with it. Waits until that is there
  bridge.py opening                  the same for the start of the app
  bridge.py leave                    close the app. "leave apart" does that only when it was opened with -apart

tour.py goes through the app with these and compares the times with those of an earlier run.
Build the app with --dart-define=DEV_BRIDGE=http://<this pc>:8787 for it to connect.
Only the TV and this PC may use the server.
"""
import http.server, itertools, json, os, pathlib, queue, select, socket, subprocess, sys, time, urllib.request

THIS_PC = "127.0.0.1"
FIRST = "first"

PORT = int(os.environ.get("BRIDGE_PORT", "8787"))
POLL_SECONDS = 20
# The app gives up on coming to rest after twenty seconds of its own count, and a busy device counts slowly.
ANSWER_SECONDS = 40
KEY_PAUSE = 0.12
COMMANDS = {
    "hold", "type", "shot", "frames", "texts", "heard", "read", "info", "open", "go", "times", "opening", "leave",
    "drag", "jump", "subtitle", "picture", "device", "awake", "hide",
}


class Bridge(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    tv, folder = "", pathlib.Path()
    commands, answers, ids, used = queue.Queue(), {}, itertools.count(1), queue.SimpleQueue()

    def log_message(self, *_):
        pass

    def reply(self, status, body=b""):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def is_allowed(self):
        if self.tv == FIRST and self.path == "/next":
            Bridge.tv = self.client_address[0]
        if self.client_address[0] in (THIS_PC, self.tv):
            return True
        self.reply(403)
        return False

    def do_GET(self):
        if not self.is_allowed():
            return
        try:
            command = self.next_command()
        except queue.Empty:
            return self.reply(204)
        if self.has_left():
            self.commands.put(command)
            self.close_connection = True
            return
        self.reply(200, json.dumps(command).encode())

    def next_command(self):
        """Leaves out those that nobody waits for any more. A key pressed long after it was meant does harm."""
        while (command := self.commands.get(timeout=POLL_SECONDS))["id"] not in self.answers:
            pass
        return command

    def has_left(self):
        """An app that was closed or replaced leaves its last question behind."""
        if not select.select([self.connection], [], [], 0)[0]:
            return False
        try:
            return not self.connection.recv(1, socket.MSG_PEEK)
        except OSError:
            return True

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if not self.is_allowed():
            return
        _, kind, *rest = self.path.split("/")
        if kind == "log":
            with (self.folder / "log.txt").open("a") as log:
                log.write(f"{time.strftime('%H:%M:%S')} {body.decode()}\n")
        elif kind == "screenshot":
            (self.folder / f"{pathlib.Path(rest[0]).name}.png").write_bytes(body)
        elif kind == "done":
            self.answers.pop(int(rest[0]), queue.Queue()).put(body)
        elif kind == "use":
            self.used.put(body.decode())
        elif kind == "used":
            return self.reply(200, json.dumps([self.used.get() for _ in range(self.used.qsize())]).encode())
        elif kind == "target":
            return self.reply(200, json.dumps({"address": self.tv}).encode())
        elif kind == "command" and self.client_address[0] == THIS_PC:
            number, answer = next(self.ids), queue.Queue()
            self.answers[number] = answer
            self.commands.put({"id": number, **json.loads(body)})
            try:
                return self.reply(200, answer.get(timeout=ANSWER_SECONDS))
            except queue.Empty:
                self.answers.pop(number, None)
                return self.reply(504, b'{"error": "the TV did not answer"}')
        self.reply(204)


def listen(tv, folder):
    """Serves in a process of its own. Not beside another one: what is said to that reaches whatever device it belongs to."""
    with socket.socket() as place:
        place.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            place.bind(("0.0.0.0", PORT))
        except OSError as error:
            sys.exit(f"Something else listens at {PORT}, maybe for another device. Choose another with BRIDGE_PORT ({error})")
    with (folder / "bridge.log").open("a") as log:
        return subprocess.Popen([sys.executable, pathlib.Path(__file__), "serve", tv, folder / "bridge"], stdout=log, stderr=log, stdin=subprocess.DEVNULL)


def ask(path, question):
    request = urllib.request.Request(f"http://{THIS_PC}:{PORT}/{path}", json.dumps(question).encode())
    with urllib.request.urlopen(request, timeout=ANSWER_SECONDS + 5) as response:
        return response.read().decode()


def send(name, value=""):
    return ask("command", {"name": name, "value": value})


def signin(folder, name=None, is_alone=True):
    """Everyone on a test server has the same password. The TV does not reach it at the address this PC uses."""
    state = json.loads(pathlib.Path(folder, "server.json").read_text())
    tv = json.loads(ask("target", ""))["address"]
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as way:
        way.connect((tv, PORT))
        this_pc = way.getsockname()[0]
    person = {"username": name or state["username"], "password": state["password"]}
    return send("signin", json.dumps({"url": state["url"].replace(THIS_PC, this_pc), "isAlone": is_alone, **person}))


def main():
    command, *values = sys.argv[1:] or ["help"]
    if command == "serve":
        Bridge.tv, Bridge.folder = values[0], pathlib.Path(values[1])
        Bridge.folder.mkdir(parents=True, exist_ok=True)
        http.server.ThreadingHTTPServer(("0.0.0.0", PORT), Bridge).serve_forever()
    elif command == "key":
        for key in values:
            answer = send("key", key)
            time.sleep(KEY_PAUSE)
        print(answer)
    elif command == "signin":
        print(signin(*values))
    elif command == "used":
        print(ask("used", ""))
    elif command in COMMANDS:
        print(send(command, " ".join(values)))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
