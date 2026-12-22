#!/usr/bin/env python3
"""Drives a development build on the TV from this PC.

  bridge.py serve <tv address> <folder for logs and screenshots>
  bridge.py key down down select     press keys: up down left right select back playpause play pause stop
                                     forward rewind next previous channelup channeldown
  bridge.py hold right 30            hold a key for that many repeats
  bridge.py type "some text"         type on the on-screen keyboard
  bridge.py shot home                take a screenshot (video itself cannot be captured)
  bridge.py frames                   frame timing since the last hold or frames
  bridge.py info                     memory, focus and whether the app is on screen

Build the app with --dart-define=DEV_BRIDGE=http://<this pc>:8787 for it to connect.
Only the TV and this PC may use the server.
"""
import http.server, itertools, json, os, pathlib, queue, select, socket, sys, time, urllib.request

PORT = int(os.environ.get("BRIDGE_PORT", "8787"))
POLL_SECONDS = 20
ANSWER_SECONDS = 25
KEY_PAUSE = 0.12


class Bridge(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    tv, folder = "", pathlib.Path()
    commands, answers, ids = queue.Queue(), {}, itertools.count(1)

    def log_message(self, *_):
        pass

    def reply(self, status, body=b""):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def is_allowed(self):
        if self.client_address[0] in ("127.0.0.1", self.tv):
            return True
        self.reply(403)
        return False

    def do_GET(self):
        if not self.is_allowed():
            return
        try:
            command = self.commands.get(timeout=POLL_SECONDS)
        except queue.Empty:
            return self.reply(204)
        if self.has_left():
            self.commands.put(command)
            self.close_connection = True
            return
        self.reply(200, json.dumps(command).encode())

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
        elif kind == "command" and self.client_address[0] == "127.0.0.1":
            number, answer = next(self.ids), queue.Queue()
            self.answers[number] = answer
            self.commands.put({"id": number, **json.loads(body)})
            try:
                return self.reply(200, answer.get(timeout=ANSWER_SECONDS))
            except queue.Empty:
                self.answers.pop(number, None)
                return self.reply(504, b'{"error": "the TV did not answer"}')
        self.reply(204)


def send(name, value=""):
    request = urllib.request.Request(f"http://127.0.0.1:{PORT}/command", json.dumps({"name": name, "value": value}).encode())
    with urllib.request.urlopen(request, timeout=ANSWER_SECONDS + 5) as response:
        return response.read().decode()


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
    elif command in ("hold", "type", "shot", "frames", "info"):
        print(send(command, " ".join(values)))
    else:
        sys.exit(__doc__)


main()
