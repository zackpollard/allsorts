#!/usr/bin/env python3
"""Starts a private Jellyfin server with generated media, for development and tests.

Usage: start.py <data dir> [--version 12.4] [--port 18096]
Prints the address and sign-in, and writes them to <data dir>/server.json. Besides the administrator there are
"guest", who has no password, and "junior", who has the same password and sees only what is rated U or PG.
The first start generates the media, which takes a few minutes. Later starts reuse it.
"""
import argparse, json, pathlib, secrets, subprocess, sys

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import library, media

parser = argparse.ArgumentParser()
parser.add_argument("data", type=pathlib.Path)
parser.add_argument("--version", default="12.4")
parser.add_argument("--port", type=int, default=18096)
parser.add_argument("--name", help="name of the container, to run several side by side")
parser.add_argument("--address", help="this PC's address on the network, so that TVs can find the server by themselves")
options = parser.parse_args()
data = options.data.resolve()
config, state_file = data / f"config-{options.version}", data / "server.json"
name = options.name or f"jellyfin-test-{options.version}"

data.mkdir(parents=True, exist_ok=True)
media.make(data)
subprocess.run(["docker", "rm", "-f", name], capture_output=True)
# A server keeps what it once read about its media, so new media gets a new server. The old one is set aside.
stamp = config / "media-version"
known = stamp.read_text() if stamp.exists() else "1"
if config.exists() and known != str(media.VERSION):
    if not state_file.exists():
        sys.exit(f"{config} already exists and was not made by this script")
    config.rename(data / f"outdated-{config.name}-{known}")
config.mkdir(exist_ok=True)
stamp.write_text(str(media.VERSION))
discovery = ["-p", "7359:7359/udp", "-e", f"JELLYFIN_PublishedServerUrl=http://{options.address}:{options.port}"] if options.address else []
uid = subprocess.check_output(["id", "-u"], text=True).strip()
subprocess.run(["docker", "run", "-d", "--name", name, "--user", uid, "-p", f"{options.port}:8096", *discovery, "-v", f"{config}:/config",
                "-v", f"{data / 'media'}:/media:ro", f"jellyfin/jellyfin:{options.version}"], check=True, stdout=subprocess.DEVNULL)
server = library.Server(f"http://127.0.0.1:{options.port}")
info = server.wait_until_ready()
# Every server in this folder has the same accounts. The password is written down first, in case the set-up is interrupted.
state = json.loads(state_file.read_text()) if state_file.exists() else {"password": secrets.token_urlsafe(9)}
state_file.write_text(json.dumps(state))
accounts = library.set_up(server, info, state["password"])
state = {"url": server.url, "port": options.port, "version": info["Version"], **accounts[0], "token": server.token, "users": accounts}
state_file.write_text(json.dumps(state))
found = library.scan(server)
library.add_lists(server)
print(json.dumps({"server": server.url, "version": info["Version"], "user": state["username"], "videos": found, "expected": media.VIDEOS}))
