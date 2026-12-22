#!/usr/bin/env python3
"""Starts a private Jellyfin server with generated media, for development and tests.

Usage: start.py <data dir> [--version 12.4] [--port 18096]
Prints the address and sign-in, and writes them to <data dir>/server.json.
"""
import argparse, json, pathlib, secrets, shutil, subprocess, sys, time, urllib.error, urllib.request

parser = argparse.ArgumentParser()
parser.add_argument("data", type=pathlib.Path)
parser.add_argument("--version", default="12.4")
parser.add_argument("--port", type=int, default=18096)
parser.add_argument("--name", help="name of the container, to run several side by side")
parser.add_argument("--address", help="this PC's address on the network, so that TVs can find the server by themselves")
options = parser.parse_args()
data = options.data.resolve()
media, config = data / "media", data / f"config-{options.version}"
name = options.name or f"jellyfin-test-{options.version}"
base = f"http://127.0.0.1:{options.port}"
IDENTITY = 'MediaBrowser Client="test-server", Device="setup", DeviceId="setup", Version="1"'

MOVIES = [("The Glass Harbour", 2019, "A lighthouse keeper finds a door beneath the tide."),
          ("Northern Static", 2021, "Two radio operators hear tomorrow's news."),
          ("Paper Satellites", 2017, "A small town launches its own space programme."),
          ("The Long Interval", 2023, "A pianist refuses to finish her last concert."),
          ("Copper Valley", 2015, "A mining family digs up something that hums."),
          ("Second Hand Summer", 2022, "Three siblings rent out their childhood home."),
          ("Orbit of Small Things", 2024, "A botanist grows a forest in low orbit."),
          ("Quiet Engines", 2020, "The last night train crosses a sleeping country.")]
SHOWS = [("Harbour Lights", 2020, 2, 3), ("The Cartographers", 2022, 1, 4)]


def ffmpeg(*arguments):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *map(str, arguments)], check=True, stdin=subprocess.DEVNULL)


def art(folder, seed):
    hue = seed * 47 % 360
    for file, size in (("poster.jpg", "600x900"), ("backdrop.jpg", "1920x1080")):
        ffmpeg("-f", "lavfi", "-i", f"gradients=s={size}:c0=0x203050:c1=0xE0B080:x0=0:y0=0:nb_colors=2:seed={seed},hue=h={hue}", "-frames:v", 1, "-update", 1, folder / file)


def make_media():
    if (media / "done").exists():
        return
    marker = media / "generated-by-start.py"
    if media.exists() and not marker.exists():
        sys.exit(f"{media} already exists and was not made by this script")
    shutil.rmtree(media, ignore_errors=True)
    media.mkdir(parents=True)
    marker.touch()
    clips = data / "clips"
    clips.mkdir(parents=True, exist_ok=True)
    source = ["-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=24:duration=180", "-f", "lavfi", "-i", "sine=frequency=330:duration=180"]
    ffmpeg(*source, "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", 48, "-b:v", "4M", "-c:a", "aac", "-ac", 2, clips / "h264.mkv")
    (clips / "en.srt").write_text("".join(f"{i + 1}\n00:{i * 5 // 60:02}:{i * 5 % 60:02},000 --> 00:{(i * 5 + 4) // 60:02}:{(i * 5 + 4) % 60:02},000\nSubtitle line {i + 1}\n\n" for i in range(36)))
    ffmpeg("-i", clips / "h264.mkv", "-i", clips / "en.srt", "-map", 0, "-map", "0:a", "-map", 1, "-c", "copy", "-c:s", "srt",
           "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=fra", "-metadata:s:s:0", "language=eng", clips / "tracks.mkv")
    ffmpeg("-i", clips / "h264.mkv", "-c:v", "copy", "-c:a", "dca", "-strict", -2, "-ac", 6, clips / "dts.mkv")
    variants = ["tracks", "h264", "dts"]
    for index, (title, year, plot) in enumerate(MOVIES):
        folder = media / "movies" / f"{title} ({year})"
        folder.mkdir(parents=True)
        shutil.copy(clips / f"{variants[index % 3]}.mkv", folder / f"{title} ({year}).mkv")
        (folder / "movie.nfo").write_text(f"<movie><title>{title}</title><year>{year}</year><plot>{plot}</plot><genre>Drama</genre><lockdata>true</lockdata></movie>")
        art(folder, index + 1)
    for index, (title, year, seasons, episodes) in enumerate(SHOWS):
        show = media / "shows" / f"{title} ({year})"
        show.mkdir(parents=True)
        (show / "tvshow.nfo").write_text(f"<tvshow><title>{title}</title><year>{year}</year><plot>A generated series for testing.</plot><lockdata>true</lockdata></tvshow>")
        art(show, index + 20)
        for season in range(1, seasons + 1):
            folder = show / f"Season {season:02}"
            folder.mkdir()
            for episode in range(1, episodes + 1):
                stem = folder / f"{title} S{season:02}E{episode:02}"
                shutil.copy(clips / "h264.mkv", f"{stem}.mkv")
                pathlib.Path(f"{stem}.nfo").write_text(f"<episodedetails><title>Chapter {episode}</title><season>{season}</season><episode>{episode}</episode><plot>Episode {episode} of season {season}.</plot><lockdata>true</lockdata></episodedetails>")
    (media / "done").touch()


def call(method, path, body=None, token=None):
    headers = {"Authorization": IDENTITY + (f', Token="{token}"' if token else ""), "Content-Type": "application/json"}
    request = urllib.request.Request(base + path, method=method, headers=headers, data=None if body is None else json.dumps(body).encode())
    with urllib.request.urlopen(request, timeout=30) as response:
        content = response.read()
    return json.loads(content) if content else None


def wait_until_ready():
    for _ in range(90):
        try:
            info = call("GET", "/System/Info/Public")
            # While starting, the server answers with a placeholder that lacks this field.
            if "StartupWizardCompleted" in info:
                return info
        except (OSError, ValueError):
            pass
        time.sleep(1)
    raise SystemExit("The server did not start")


make_media()
subprocess.run(["docker", "rm", "-f", name], capture_output=True)
config.mkdir(parents=True, exist_ok=True)
discovery = ["-p", "7359:7359/udp", "-e", f"JELLYFIN_PublishedServerUrl=http://{options.address}:{options.port}"] if options.address else []
uid = subprocess.check_output(["id", "-u"], text=True).strip()
subprocess.run(["docker", "run", "-d", "--name", name, "--user", uid, "-p", f"{options.port}:8096", *discovery, "-v", f"{config}:/config",
                "-v", f"{media}:/media:ro", f"jellyfin/jellyfin:{options.version}"], check=True, stdout=subprocess.DEVNULL)
info = wait_until_ready()
state_file = data / "server.json"
if not info["StartupWizardCompleted"]:
    account = {"Name": "tester", "Password": secrets.token_urlsafe(9)}
    time.sleep(2)
    call("GET", "/Startup/User")
    call("POST", "/Startup/Configuration", {"UICulture": "en-GB", "MetadataCountryCode": "GB", "PreferredMetadataLanguage": "en"})
    call("POST", "/Startup/User", account)
    call("POST", "/Startup/Complete")
    token = call("POST", "/Users/AuthenticateByName", {"Username": account["Name"], "Pw": account["Password"]})["AccessToken"]
    for title, kind, folder in (("Films", "movies", "movies"), ("Series", "tvshows", "shows")):
        call("POST", f"/Library/VirtualFolders?name={title}&collectionType={kind}&refreshLibrary=false",
             {"LibraryOptions": {"EnableInternetProviders": False, "PathInfos": [{"Path": f"/media/{folder}"}]}}, token)
    call("POST", "/Library/Refresh", token=token)
    state_file.write_text(json.dumps({"url": base, "port": options.port, "version": info["Version"], "username": account["Name"], "password": account["Password"], "token": token}))
state = json.loads(state_file.read_text())
expected = len(MOVIES) + sum(seasons * episodes for _, _, seasons, episodes in SHOWS)
for _ in range(60):
    found = call("GET", "/Items?recursive=true&includeItemTypes=Movie&includeItemTypes=Episode&limit=0", token=state["token"])["TotalRecordCount"]
    if found >= expected:
        break
    time.sleep(1)
print(json.dumps({"server": state["url"], "version": info["Version"], "user": state["username"], "videos": found, "expected": expected}))
