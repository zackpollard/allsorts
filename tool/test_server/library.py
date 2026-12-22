"""Sets the test server up through its API. Every step looks before it acts, so it can run again on a server that is already set up."""
import json, time, urllib.parse, urllib.request

IDENTITY = 'MediaBrowser Client="test-server", Device="setup", DeviceId="setup", Version="1"'
LIBRARIES = [("Films", "movies", "movies"), ("Series", "tvshows", "shows"), ("Music", "music", "music"), ("Photos", "homevideos", "photos"), ("Books", "books", "books")]
LIBRARY_OPTIONS = {"EnableInternetProviders": False, "EnableChapterImageExtraction": True, "EnableTrickplayImageExtraction": True, "UseCustomTagDelimiters": True}
# The titles are made up, so nothing found online could be right.
ONLINE_SOURCES = ["TheMovieDb", "The Open Movie Database", "MusicBrainz", "TheAudioDB", "Artwork Repository"]
DESCRIBED_ONLINE = ["Movie", "Series", "Season", "Episode", "BoxSet", "Person", "Studio", "MusicArtist", "MusicAlbum", "Audio", "MusicVideo", "Trailer", "Book"]
COLLECTIONS = {"Tales of the Sea": ["The Glass Harbour", "Two Tides", "Harbour Lights"], "Showcase": ["Nine Small Doors", "Curtain Wall", "Painted Voices", "Printed Captions", "Bright Meridian"]}
PLAYLISTS = {"Rainy Evening": ("Video", ["Quiet Engines", "Copper Valley", "Bright Meridian"]),
             "Long Drive": ("Audio", ["Kindling", "Voltage Rain", "Grey Gulls", "Waiting Room Waltz", "Moon", "Hallway"])}
PARENTAL_LIMIT = 8  # Allows U and PG.
TASK_SECONDS = 600


class Server:
    def __init__(self, url):
        self.url, self.token = url, None

    def call(self, method, path, body=None, **query):
        headers = {"Authorization": IDENTITY + (f', Token="{self.token}"' if self.token else ""), "Content-Type": "application/json"}
        address = f"{self.url}{path}?{urllib.parse.urlencode(query)}"
        request = urllib.request.Request(address, method=method, headers=headers, data=None if body is None else json.dumps(body).encode())
        with urllib.request.urlopen(request, timeout=60) as response:
            content = response.read()
        return json.loads(content) if content else None

    def items(self, *kinds, **query):
        return self.call("GET", "/Items", recursive="true", includeItemTypes=",".join(kinds), **query)

    def wait_until_ready(self):
        for _ in range(90):
            try:
                info = self.call("GET", "/System/Info/Public")
                # While starting, the server answers with a placeholder that lacks this field.
                if "StartupWizardCompleted" in info:
                    return info
            except (OSError, ValueError):
                pass
            time.sleep(1)
        raise SystemExit("The server did not start")

    def run_tasks(self, *keys):
        """Runs them side by side. One may be running already, from before the latest changes, and has to end first."""
        def wait_until_idle(key, after=None):
            for _ in range(TASK_SECONDS * 2):
                task = next(task for task in self.call("GET", "/ScheduledTasks") if task["Key"] == key)
                if task["State"] == "Idle" and (after is None or ended(task) != ended(after)):
                    return task
                time.sleep(0.5)
            raise SystemExit(f"{key} did not finish")

        def ended(task):
            return (task.get("LastExecutionResult") or {}).get("EndTimeUtc")

        tasks = [wait_until_idle(key) for key in keys]
        for task in tasks:
            self.call("POST", f"/ScheduledTasks/Running/{task['Id']}")
        for task in tasks:
            result = wait_until_idle(task["Key"], after=task)["LastExecutionResult"]
            if result["Status"] != "Completed":
                raise SystemExit(f"{task['Key']}: {result['Status']} {result.get('ErrorMessage') or ''}")


def set_up(server, info, password):
    """Returns the accounts, the administrator first."""
    accounts = [{"username": "tester", "password": password}, {"username": "guest", "password": ""}, {"username": "junior", "password": password}]
    administrator = {"Name": "tester", "Password": password}
    if not info["StartupWizardCompleted"]:
        time.sleep(2)
        server.call("GET", "/Startup/User")
        server.call("POST", "/Startup/Configuration", {"UICulture": "en-GB", "MetadataCountryCode": "GB", "PreferredMetadataLanguage": "en"})
        server.call("POST", "/Startup/User", administrator)
        server.call("POST", "/Startup/Complete")
    server.token = server.call("POST", "/Users/AuthenticateByName", {"Username": "tester", "Pw": password})["AccessToken"]
    settings = server.call("GET", "/System/Configuration")
    settings["TrickplayOptions"] |= {"EnableKeyFrameOnlyExtraction": True, "ProcessThreads": 0}
    settings["MetadataOptions"] = [{"ItemType": kind, "DisabledMetadataFetchers": ONLINE_SOURCES, "DisabledImageFetchers": ONLINE_SOURCES} for kind in DESCRIBED_ONLINE]
    server.call("POST", "/System/Configuration", settings)
    add_users(server, accounts)
    add_libraries(server)
    return accounts


def add_users(server, accounts):
    present = {user["Name"]: user for user in server.call("GET", "/Users")}
    for account in accounts:
        name = account["username"]
        user = present.get(name) or server.call("POST", "/Users/New", {"Name": name, "Password": account["password"]})
        limit = PARENTAL_LIMIT if name == "junior" else None
        server.call("POST", f"/Users/{user['Id']}/Policy", user["Policy"] | {"IsHidden": False, "MaxParentalRating": limit})


def add_libraries(server):
    present = {library["Name"] for library in server.call("GET", "/Library/VirtualFolders")}
    for name, kind, folder in LIBRARIES:
        if name not in present:
            server.call("POST", "/Library/VirtualFolders", {"LibraryOptions": {"PathInfos": [{"Path": f"/media/{folder}"}]}}, name=name, collectionType=kind, refreshLibrary="false")
    for library in server.call("GET", "/Library/VirtualFolders"):
        if library["Name"] in {name for name, _, _ in LIBRARIES}:
            server.call("POST", "/Library/VirtualFolders/LibraryOptions", {"Id": library["ItemId"], "LibraryOptions": library["LibraryOptions"] | LIBRARY_OPTIONS})


def scan(server):
    """Returns how many films and episodes the server found."""
    server.run_tasks("RefreshLibrary")
    server.run_tasks("RefreshChapterImages", "RefreshTrickplayImages")
    return server.items("Movie", "Episode", limit=0)["TotalRecordCount"]


def add_lists(server):
    ids = {item["Name"]: item["Id"] for item in server.items("Movie", "Series", "Audio")["Items"]}
    present = {item["Name"] for item in server.items("BoxSet", "Playlist")["Items"]}
    for name, titles in COLLECTIONS.items():
        if name not in present:
            server.call("POST", "/Collections", name=name, ids=",".join(ids[title] for title in titles))
    for name, (kind, titles) in PLAYLISTS.items():
        if name not in present:
            server.call("POST", "/Playlists", {"Name": name, "MediaType": kind, "Ids": ",".join(ids[title] for title in titles), "UserId": server.call("GET", "/Users/Me")["Id"]})
