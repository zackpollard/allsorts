"""Prints the IP of the Samsung TV on this network, or explains what stops an install."""
import json, socket, sys, urllib.request
from concurrent.futures import ThreadPoolExecutor

with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
    probe.connect(("192.0.2.1", 9))
    me = probe.getsockname()[0]


def ask(ip):
    try:
        socket.create_connection((ip, 8001), 1.5).close()
        with urllib.request.urlopen(f"http://{ip}:8001/api/v2/", timeout=4) as response:
            return ip, json.load(response)["device"]
    except (OSError, ValueError, KeyError):
        return None


with ThreadPoolExecutor(64) as pool:
    tvs = [tv for tv in pool.map(ask, [f"{me.rsplit('.', 1)[0]}.{n}" for n in range(1, 255)]) if tv]
if not tvs:
    sys.exit("No Samsung TV answered. Turn the TV on and try again.")
ip, tv = next((found for found in tvs if found[1].get("FrameTVSupport") == "true"), tvs[0])
print(f"Found {tv.get('name')} ({tv.get('modelName')}) at {ip}", file=sys.stderr)
if tv.get("developerMode") != "1":
    sys.exit(f"Developer Mode is off. On the TV open Apps, type 12345, turn it on with Host PC IP {me}, then restart the TV.")
if tv.get("developerIP") != me:
    sys.exit(f"The TV only accepts installs from {tv.get('developerIP')}. On the TV open Apps, type 12345, set Host PC IP to {me}, then restart the TV.")
print(ip)
