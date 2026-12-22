#!/usr/bin/env python3
"""Approves a Quick Connect code on the test server: approve.py <data dir> <code>"""
import json, pathlib, sys, urllib.request

server = json.loads((pathlib.Path(sys.argv[1]) / "server.json").read_text())
identity = f'MediaBrowser Client="test-server", Device="setup", DeviceId="setup", Version="1", Token="{server["token"]}"'
request = urllib.request.Request(f"{server['url']}/QuickConnect/Authorize?code={sys.argv[2]}", method="POST", headers={"Authorization": identity})
print(urllib.request.urlopen(request).read().decode())
