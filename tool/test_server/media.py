"""Generates the films, series, music, photos and books of the test server. Everything in them is made up."""
import concurrent.futures, hashlib, json, os, pathlib, random, shutil, subprocess, sys, tempfile
from xml.sax.saxutils import escape

import formats

VERSION = 2  # Raise it whenever the generated media changes, so that folders made earlier are rebuilt.

MOVIES = [("The Glass Harbour", 2019, "A lighthouse keeper finds a door beneath the tide."),
          ("Northern Static", 2021, "Two radio operators hear tomorrow's news."),
          ("Paper Satellites", 2017, "A small town launches its own space programme."),
          ("The Long Interval", 2023, "A pianist refuses to finish her last concert."),
          ("Copper Valley", 2015, "A mining family digs up something that hums."),
          ("Second Hand Summer", 2022, "Three siblings rent out their childhood home."),
          ("Orbit of Small Things", 2024, "A botanist grows a forest in low orbit."),
          ("Quiet Engines", 2020, "The last night train crosses a sleeping country.")]
# Each film shows off one feature. The files are named after what follows the film's own name, or after an extras folder.
SPECIAL_MOVIES = [("Two Tides", 2018, "Two versions: 1080p and 4K HEVC.", {" - 1080p": "version-1080p", " - 4K HEVC": "version-4k"}),
                  ("Nine Small Doors", 2014, "Six named chapters.", {"": "chapters"}),
                  ("Curtain Wall", 2020, "A trailer, two films behind the scenes and a deleted scene.",
                   {"": "h264", "trailers/Curtain Wall Trailer": "extra-1", "behind the scenes/Raising the Curtain": "extra-2", "behind the scenes/Painting the Wall": "extra-3",
                    "deleted scenes/The Door That Stayed Shut": "extra-4"}),
                  ("Painted Voices", 2021, "Styled ASS subtitles.", {"": "ass"}),
                  ("Printed Captions", 2013, "Image subtitles, as on a Blu-ray.", {"": "pgs"}),
                  ("A Very Long Afternoon", 2012, "Ninety minutes with a clock, for resuming.", {"": "long"}),
                  ("Bright Meridian", 2022, "4K HDR10 with surround sound.", {"": "hdr10"})]
# Episodes per season, starting with the specials.
SHOWS = [("Harbour Lights", 2020, "h264", (0, 3, 3)), ("The Cartographers", 2022, "h264", (0, 4)), ("The Long Orbit", 2023, "episode", (2, 3, 3))]
THEMED_SHOW = "The Long Orbit"
VIDEOS = len(MOVIES) + len(SPECIAL_MOVIES) + sum(sum(seasons) for _, _, _, seasons in SHOWS)

CAST = ["Ada Fenwick", "Bruno Castellane", "Ines Okonjo", "Tobias Hallgarten", "Mirela Voss", "Kofi Lindgren", "Saoirse Pell", "Emil Tarrant", "Yuki Brandt", "Oriel Santos"]
CREW = ["Greta Holloway", "Anton Reyes-Moss", "Philippa Drum"]
ROLES = ["The Keeper", "Captain Marsh", "Dr Elm", "Aunt Vesper", "The Stranger", "Radio Operator", "Young Tom", "The Conductor"]
GENRES = ["Adventure", "Comedy", "Mystery", "Science Fiction", "Romance", "Thriller"]
STUDIOS = ["Lantern Pictures", "Northlight Studio", "Tin Roof Films"]
TAGS = ["slow burn", "based on nothing", "seaside", "night", "award winner"]
RATINGS = ["U", "PG", "12A", "15", "18"]

ARTISTS = ["Low Tide Orchestra", "Paper Engines", "Mara Quill", "Kilo Parade", "Otis Fairweather", "Junie Marlow", "Various Artists"]
# Album artist, album, year, genre, file type, and the tracks of each disc. A track can name its own artist after a bar.
ALBUMS = [("Low Tide Orchestra", "Harbour Songs", 2016, "Ambient", "mp3", ["First Light on Water,Rope and Bell,The Ferry Home,Fog Signal"]),
          ("Low Tide Orchestra", "Saltwater Hymns", 2019, "Ambient;Classical", "flac", ["Undertow,Grey Gulls,Evensong"]),
          ("Paper Engines", "First Ignition", 2014, "Rock", "mp3", ["Kindling,Second Spark,Folded Wings,Burn the Manual"]),
          ("Paper Engines", "Night Shift", 2018, "Rock", "mp3", ["Clocking In,Vending Machine Light,Last Bus"]),
          ("Mara Quill", "Small Rooms", 2020, "Folk", "m4a", ["Kitchen,Hallway,Attic,The Room We Never Used"]),
          ("Kilo Parade", "Circuit Garden", 2021, "Electronic", "mp3", ["Seedling,Copper Leaf,Voltage Rain", "Night Bloom,Compost,Harvest Loop"]),
          ("Kilo Parade;Mara Quill", "Borrowed Light", 2023, "Electronic;Folk", "opus", ["Lamp|Kilo Parade;Mara Quill,Mirror|Mara Quill,Moon|Kilo Parade"]),
          ("Various Artists", "Songs for Empty Stations", 2022, "Jazz", "mp3",
           ["Platform Nine|Otis Fairweather,Lost Property|Low Tide Orchestra,Waiting Room Waltz|Junie Marlow,Last Call|Otis Fairweather"])]
SYNCED_ALBUM, PLAIN_ALBUM = "First Ignition", "Night Shift"
LYRICS = ["{} is all we had", "A pocket of matches and a map", "We walked until the road ran out", "And the road ran out of us", "Say it again, say it slow", "{}, and off we go"]
CODECS = {"mp3": ["-c:a", "libmp3lame", "-b:a", "192k"], "flac": ["-c:a", "flac"], "m4a": ["-c:a", "aac", "-b:a", "192k"], "opus": ["-c:a", "libopus", "-b:a", "128k", "-ar", 48000]}

PHOTO_ALBUMS = {"Harbour Walk": 8, "Harbour Walk/Boats": 5, "Mountain Week/Day One": 6, "Mountain Week/Day Two": 5}
PHOTO_SIZES = [(4000, 3000), (3000, 4000), (1920, 1080), (1080, 1920), (6000, 2000), (2400, 2400)]
GRADIENT = "gradients=c0=0x203050:c1=0xE0B080:c2=0x7A3B5E:c3=0x2F8F83"  # Colours left out would differ on every run.
PATTERNS = [GRADIENT + ":nb_colors=4:type=spiral:size={}:seed={}", "zoneplate=size={}:kx2=20:ky2=30:kxy={}", GRADIENT + ":nb_colors=4:type=radial:size={}:seed={}",
            "mandelbrot=size={}:start_scale=0.4:start_x=-0.745:start_y=0.1{}", GRADIENT + ":nb_colors=3:type=square:size={}:seed={}", "colorspectrum=size={}:type=black:rate={}+1"]

CLIP_SECONDS, SHORT_SECONDS, LONG_PART_SECONDS, LONG_PARTS = 180, 60, 300, 18
# Jellyfin has no media segments without a plugin, not even for ones added to its database. These episode chapters are named
# the way its "Chapter Segments Provider" plugin expects, so installing that is all it takes to get them.
CHAPTERS = {"chapters": ["The Hallway", "A Key Without a Lock", "The Third Door", "Water Rising", "The Eighth Door", "Out Through the Ninth"],
            "episode": ["Recap", "Intro", "Part One", "Part Two", "Part Three", "Outro"]}
CAPTION_WIDTH, CAPTION_HEIGHT, CAPTION_SECONDS = 1000, 90, 5
PICTURE_SHRINK = 4  # Patterns are drawn this much smaller, which looks the same and is much faster.


def ffmpeg(*arguments, **options):
    return subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *map(str, arguments)], check=True, stdin=subprocess.DEVNULL, **options)


def stamp(seconds, separator="."):
    return f"{int(seconds) // 3600:02}:{int(seconds) // 60 % 60:02}:{int(seconds) % 60:02}{separator}{int(seconds * 100) % 100:02}"


def label(text, size="h/12", y="h*0.8"):
    return f"drawtext=font=Sans:text='{text}':fontcolor=white:borderw=4:fontsize={size}:x=(w-tw)/2:y={y}"


def picture(target, width, height, seed, text=""):
    target.parent.mkdir(parents=True, exist_ok=True)
    pattern = PATTERNS[seed % len(PATTERNS)].format(f"{width // PICTURE_SHRINK}x{height // PICTURE_SHRINK}", seed)
    title = f",{label(text, min(height // 12, width * 5 // 3 // len(text)))}" if text else ""
    ffmpeg("-f", "lavfi", "-i", f"{pattern},hue=h={seed * 47 % 360},scale={width}:{height}{title}", "-frames:v", 1, "-update", 1, target)


def element(tag, value):
    content = "".join(element(*field) for field in value) if isinstance(value, list) else escape(str(value))
    return f"<{tag}>{content}</{tag}>"


def nfo(target, root, *fields):
    """Locked, so that the server does not look for more online."""
    target.write_text(element(root, [*fields, ("lockdata", "true")]))


def details(title, year, plot, seed):
    """What a film or series says about itself. The same seed always gives the same answers."""
    pick = random.Random(seed)
    people = [(name, pick.choice(ROLES), "Actor") for name in pick.sample(CAST, 5)] + [(CREW[seed % 3], "", "Director"), (CREW[(seed + 1) % 3], "", "Writer")]
    date = f"{seed % 12 + 1:02}-{seed % 28 + 1:02}"
    return [("title", title), ("year", year), ("plot", plot), ("tagline", f"{title}. Nothing more."), ("premiered", f"{year}-{date}"), ("dateadded", f"2025-{date} 12:00:00"),
            ("mpaa", RATINGS[seed % len(RATINGS)]), ("rating", round(pick.uniform(4.5, 9.4), 1)), ("criticrating", pick.randrange(30, 99)),
            *(("genre", genre) for genre in ["Drama", *pick.sample(GENRES, 2)]), ("studio", STUDIOS[seed % len(STUDIOS)]), *(("tag", tag) for tag in pick.sample(TAGS, 2)),
            *(person(name, role, kind, order) for order, (name, role, kind) in enumerate(people))]


def person(name, role, kind, order):
    return "actor", [("name", name), ("role", role), ("type", kind), ("order", order), ("thumb", f"/media/people/{name}.jpg")]


class Builder:
    def __init__(self, data, pool):
        self.media, self.clips, self.pool, self.jobs = data / "media", data / "clips", pool, []
        self.clips.mkdir(exist_ok=True)

    def run(self, function, *arguments):
        self.jobs.append(self.pool.submit(function, *arguments))
        return self.jobs[-1]

    def clip(self, name, *arguments):
        """Names the file after the command that makes it, so that it is made once. Arguments can be other clips, which come earlier in the queue."""
        def build():
            command = [argument.result() if isinstance(argument, concurrent.futures.Future) else str(argument) for argument in arguments]
            stem, extension = name.split(".")
            file = f"{stem}-{hashlib.sha256(json.dumps(command).encode()).hexdigest()[:12]}.{extension}"
            if not (self.clips / file).exists():
                ffmpeg(*command, f"unfinished-{file}", cwd=self.clips)
                (self.clips / f"unfinished-{file}").rename(self.clips / file)
            return file

        return self.run(build)

    def input(self, name, content):
        """A small file that a clip is made from, named after its content for the same reason."""
        stem, extension = name.split(".")
        file = f"{stem}-{hashlib.sha256(content).hexdigest()[:12]}.{extension}"
        (self.clips / file).write_bytes(content)
        return file

    def link(self, clip, target):
        target.parent.mkdir(parents=True, exist_ok=True)
        self.run(lambda: os.link(self.clips / clip.result(), target))

    def art(self, folder, seed, title):
        self.run(picture, folder / "poster.jpg", 600, 900, seed, title)
        self.run(picture, folder / "backdrop.jpg", 1920, 1080, seed)


def make_clips(build):
    def source(size, seconds, tone=330, text=""):
        drawing = f",{label(text)}" if text else ""
        return ["-f", "lavfi", "-i", f"testsrc2=size={size}:rate=24:duration={seconds}{drawing}", "-f", "lavfi", "-i", f"sine=frequency={tone}:duration={seconds}"]

    def chapters(name, titles):
        length = CLIP_SECONDS * 1000 // len(titles)
        marks = "".join(f"[CHAPTER]\nTIMEBASE=1/1000\nSTART={index * length}\nEND={(index + 1) * length}\ntitle={title}\n" for index, title in enumerate(titles))
        return build.clip(f"{name}.mkv", "-i", clips["h264"], "-i", build.input(f"{name}.txt", f";FFMETADATA1\n{marks}".encode()), "-map", 0, "-map_chapters", 1, "-c", "copy")

    def subtitled(name, subtitles, *arguments):
        return build.clip(f"{name}.mkv", "-i", clips["h264"], "-i", subtitles, "-map", 0, "-map", 1, "-c", "copy", *arguments, "-metadata:s:s:0", "language=eng")

    h264 = ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", 48]
    stereo = ["-c:a", "aac", "-ac", 2]
    hevc = ["-c:v", "libx265", "-preset", "ultrafast", "-tag:v", "hvc1"]
    hdr10 = ("log-level=error:keyint=48:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:"
             "master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,400")
    clips = {"h264": build.clip("h264.mkv", *source("1920x1080", CLIP_SECONDS), *h264, "-b:v", "4M", *stereo)}
    clips["version-4k"] = build.clip("version-4k.mkv", *source("3840x2160", SHORT_SECONDS, 440, "4K HEVC"), *hevc,
                                     "-pix_fmt", "yuv420p", "-b:v", "18M", "-x265-params", "log-level=error:keyint=48", *stereo)
    clips["hdr10"] = build.clip("hdr10.mkv", *source("3840x2160", SHORT_SECONDS, 440, "HDR10"), *hevc,
                                "-pix_fmt", "yuv420p10le", "-b:v", "25M", "-x265-params", hdr10, "-c:a", "eac3", "-ac", 6)
    clips["version-1080p"] = build.clip("version-1080p.mkv", *source("1920x1080", SHORT_SECONDS, 440, "1080p"), *h264, "-b:v", "6M", *stereo)
    captions = build.input("captions.srt", "".join(f"{i + 1}\n{stamp(i * CAPTION_SECONDS, ',')}0 --> {stamp((i + 1) * CAPTION_SECONDS - 1, ',')}0\nSubtitle line {i + 1}\n\n"
                                                 for i in range(CLIP_SECONDS // CAPTION_SECONDS)).encode())
    clips["tracks"] = build.clip("tracks.mkv", "-i", clips["h264"], "-i", captions, "-map", 0, "-map", "0:a", "-map", 1, "-c", "copy", "-c:s", "srt",
                                 "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=fra", "-metadata:s:s:0", "language=eng")
    clips["dts"] = build.clip("dts.mkv", "-i", clips["h264"], "-c:v", "copy", "-c:a", "dca", "-strict", -2, "-ac", 6)
    for name, titles in CHAPTERS.items():
        clips[name] = chapters(name, titles)
    for number in range(1, 5):
        clips[f"extra-{number}"] = build.clip(f"extra-{number}.mkv", *source("1280x720", 20, 200 + number * 60, f"Extra {number}"), *h264, "-b:v", "2M", *stereo)
    clips["ass"] = subtitled("ass", build.input("styled.ass", styled_subtitles().encode()))
    clips["pgs"] = subtitled("pgs", build.run(lambda: build.input("captions.sup", image_subtitles())))
    # A still picture with a clock costs next to nothing to store. The parts are encoded side by side and joined without encoding again.
    still = f"{GRADIENT}:size=640x360:rate=1:duration={LONG_PART_SECONDS}:speed=0.00001:seed=7"
    clocks = [label("%{pts\\:hms\\:" + str(part * LONG_PART_SECONDS) + "}", "h/5", "(h-th)/2") for part in range(LONG_PARTS)]
    parts = [build.clip(f"long-{part}.mkv", "-f", "lavfi", "-i", f"{still},{clock},fps=24", "-c:v", "libx264", "-threads", 1, "-pix_fmt", "yuv420p", "-g", 48, "-crf", 28)
             for part, clock in enumerate(clocks)]
    sound = build.clip("long.m4a", "-f", "lavfi", "-i", f"sine=frequency=220:beep_factor=4:duration={LONG_PARTS * LONG_PART_SECONDS}", "-c:a", "aac", "-b:a", "48k")
    order = build.run(lambda: build.input("long.txt", "".join(f"file '{part.result()}'\n" for part in parts).encode()))
    clips["long"] = build.clip("long.mkv", "-f", "concat", "-i", order, "-i", sound, "-map", 0, "-map", 1, "-c", "copy")
    return clips


def styled_subtitles():
    line = "Dialogue: 0,{},{},{},,0,0,0,,{}\n".format
    looks = ["Plain dialogue, then {\\i1}italic{\\i0}, {\\b1}bold{\\b0} and {\\c&H00FFFF&}yellow{\\r}", "- Two speakers at once\\N- and the second one answers",
             "{\\fad(600,600)}Fades in and out", "{\\k60}Ka{\\k60}ra{\\k60}o{\\k60}ke {\\k80}line", "{\\blur6\\bord8}A soft, thick outline", "{\\t(0,3000,\\fscx160\\fscy160\\c&H4040FF&)}Grows and turns red"]
    events = "".join(line(stamp(start)[1:], stamp(start + 4)[1:], "Default", looks[start // 5 % len(looks)]) for start in range(0, CLIP_SECONDS, 5))
    signs = ["{\\pos(420,300)\\frz18}HARBOUR ROAD", "{\\move(1900,140,20,140)}This sign crosses the screen",
             "{\\an7\\pos(1500,520)\\p1\\c&H60C040&}m 0 0 l 240 0 240 120 120 180 0 120{\\p0}"]
    events += "".join(line(stamp(start)[1:], stamp(start + 12)[1:], "Sign", sign) for start in range(0, CLIP_SECONDS, 15) for sign in signs)
    fields = ("Fontname,Fontsize,PrimaryColour,SecondaryColour,OutlineColour,BackColour,Bold,Italic,Underline,StrikeOut,ScaleX,ScaleY,Spacing,Angle,"
              "BorderStyle,Outline,Shadow,Alignment,MarginL,MarginR,MarginV,Encoding")
    return (f"[Script Info]\nTitle: Styled\nScriptType: v4.00+\nPlayResX: 1920\nPlayResY: 1080\nWrapStyle: 0\nScaledBorderAndShadow: yes\n\n[V4+ Styles]\nFormat: Name,{fields}\n"
            "Style: Default,Sans,64,&H00FFFFFF,&H0000A5FF,&H00202020,&H80000000,0,0,0,0,100,100,0,0,1,4,2,2,80,80,60,1\n"
            "Style: Sign,Serif,72,&H0080E0FF,&H00FFFFFF,&H00602000,&H00000000,-1,0,0,0,100,100,4,0,1,3,0,5,0,0,0,1\n\n"
            f"[Events]\nFormat: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text\n{events}")


def image_subtitles():
    """The text is drawn by ffmpeg, one frame per caption."""
    count = CLIP_SECONDS // CAPTION_SECONDS
    text = label("Printed caption %{eif\\:n+1\\:d}", 60, "(h-th)/2")
    drawing = f"color=black:size={CAPTION_WIDTH}x{CAPTION_HEIGHT}:rate=1:duration={count},format=gray,{text}"
    frames = ffmpeg("-f", "lavfi", "-i", drawing, "-f", "rawvideo", "-pix_fmt", "gray", "-", stdout=subprocess.PIPE).stdout
    size = CAPTION_WIDTH * CAPTION_HEIGHT
    return formats.encode_pgs([frames[at:at + size] for at in range(0, len(frames), size)], CAPTION_WIDTH, CAPTION_HEIGHT, 1, CAPTION_SECONDS, CAPTION_SECONDS - 1)


def make_movies(build, clips):
    variants = ["tracks", "h264", "dts"]
    plain = [(*movie, {"": variants[index % 3]}) for index, movie in enumerate(MOVIES)]
    for seed, (title, year, plot, files) in enumerate(plain + SPECIAL_MOVIES, 1):
        folder = build.media / "movies" / f"{title} ({year})"
        for name, clip in files.items():
            build.link(clips[clip], folder / f"{name if '/' in name else folder.name + name}.mkv")
        nfo(folder / "movie.nfo", "movie", *details(title, year, plot, seed))
        build.art(folder, seed, title)


def make_shows(build, clips):
    for seed, (title, year, clip, seasons) in enumerate(SHOWS, 20):
        show = build.media / "shows" / f"{title} ({year})"
        show.mkdir(parents=True)
        nfo(show / "tvshow.nfo", "tvshow", *details(title, year, "A generated series for testing.", seed), ("status", "Ended"))
        build.art(show, seed, title)
        build.run(ffmpeg, "-f", "lavfi", "-i", f"color=black@0:size=800x310,format=rgba,{label(title, 80, '(h-th)/2')}", "-frames:v", 1, "-update", 1, show / "logo.png")
        for season, episodes in enumerate(seasons):
            if not episodes:
                continue
            folder = show / f"Season {season:02}"
            build.run(picture, folder / "poster.jpg", 600, 900, seed + season, f"Season {season}" if season else "Specials")
            for episode in range(1, episodes + 1):
                stem = f"{title} S{season:02}E{episode:02}"
                build.link(clips[clip], folder / f"{stem}.mkv")
                facts = [("title", f"Chapter {episode}"), ("plot", f"Episode {episode} of season {season}.")]
                if not season:
                    facts = [("title", f"Special {episode}"), ("plot", "Belongs before season 2."), ("airsbefore_season", 2), ("airsbefore_episode", 1)]
                nfo(folder / f"{stem}.nfo", "episodedetails", *facts, ("season", season), ("episode", episode), ("aired", f"{year + season}-03-{episode * 7:02}"),
                    ("rating", 6 + episode / 2), person(CAST[(seed + episode) % len(CAST)], "Visitor", "GuestStar", 0))
        if title == THEMED_SHOW:
            build.run(ffmpeg, "-f", "lavfi", "-i", melody(262, 3, 30), *CODECS["mp3"], show / "theme.mp3")


def melody(base, tempo, seconds):
    """A rising major chord, over and over."""
    step = f"floor(mod(t*{tempo},4))"
    return f"aevalsrc='0.3*sin(2*PI*t*{base}*pow(2,(4*{step}-eq({step},2))/12))*exp(-2*mod(t*{tempo},1))':sample_rate=44100:duration={seconds}"


def make_music(build):
    # An artist without a folder would be looked up online.
    for seed, artist in enumerate(ARTISTS):
        home = build.media / "music" / artist
        home.mkdir(parents=True)
        nfo(home / "artist.nfo", "artist", ("name", artist), ("biography", f"{artist} can only be heard on this test server."))
        build.run(picture, home / "folder.jpg", 1000, 1000, seed + 3, artist)
    number = 0
    for seed, (artist, album, year, genre, extension, discs) in enumerate(ALBUMS, 30):
        folder = build.media / "music" / artist.split(";")[0] / f"{album} ({year})"
        build.run(picture, folder / "cover.jpg", 1000, 1000, seed, album)
        for disc, tracks in enumerate(discs, 1):
            shelf = folder / f"Disc {disc}" if len(discs) > 1 else folder
            shelf.mkdir(parents=True, exist_ok=True)
            tracks = tracks.split(",")
            for position, track in enumerate(tracks, 1):
                number += 1
                title, _, performer = track.partition("|")
                seconds = 20 + number * 7 % 21
                tags = {"title": title, "artist": performer or artist, "album_artist": artist, "album": album, "date": year, "genre": genre,
                        "track": f"{position}/{len(tracks)}", "disc": f"{disc}/{len(discs)}"}
                file = shelf / f"{position:02} {title}.{extension}"
                build.run(ffmpeg, "-f", "lavfi", "-i", melody(round(130.8 * 2 ** (number * 5 % 24 / 12), 1), 1.5 + number % 5 / 2, seconds), *CODECS[extension],
                          *(option for key, value in tags.items() for option in ("-metadata", f"{key}={value}")), file)
                lines = [line.format(title) for line in LYRICS]
                if album == SYNCED_ALBUM:
                    file.with_suffix(".lrc").write_text(f"[ti:{title}]\n[ar:{artist}]\n" + "".join(f"[{stamp(1 + index * 3)[3:]}]{line}\n" for index, line in enumerate(lines)))
                if album == PLAIN_ALBUM:
                    file.with_suffix(".txt").write_text("\n".join(lines))


def make_photos(build):
    number = 0
    for folder, count in PHOTO_ALBUMS.items():
        for index in range(1, count + 1):
            width, height = PHOTO_SIZES[number % len(PHOTO_SIZES)]
            file = build.media / "photos" / folder / f"{pathlib.PurePath(folder).name} {index:02}.jpg"
            job = build.run(picture, file, width, height, number, f"{width} x {height}")
            number += 1
    build.run(lambda: (job.result(), formats.turn_sideways(file)))


def make_books(build):
    books = build.media / "books"

    def epub():
        folder = books / "The Tin Gardener"
        picture(folder / "cover.jpg", 800, 1200, 2, "The Tin Gardener")
        text = "This is paragraph {0} of chapter {1}. The gardener oiled his hands, counted the seeds and waited for rain. " * 4
        chapters = [(f"Chapter {number}", [text.format(part, number) for part in range(1, 7)]) for number in range(1, 5)]
        formats.write_epub(folder / "The Tin Gardener.epub", folder / "cover.jpg", "The Tin Gardener", "Philippa Drum", "A gardener made of tin grows things made of leaves.", chapters)

    def pdf():
        folder = books / "Field Guide to Lighthouses"
        picture(folder / "cover.jpg", 800, 1200, 0, "Field Guide")
        formats.write_pdf(folder / "Field Guide to Lighthouses.pdf", "Field Guide to Lighthouses",
                          [[f"Lighthouse {page}", *(f"Note {line}: seen from {page * line} miles away on a clear night." for line in range(1, 21))] for page in range(1, 9)])

    def comic():
        folder = books / "Captain Barnacle"
        picture(folder / "cover.jpg", 1200, 1800, 5, "Captain Barnacle")
        numbers = range(1, 9)
        facts = [("Title", "The Sunken Library"), ("Series", "Captain Barnacle"), ("Number", 1), ("Summary", "The captain returns a book, late."), ("Year", 2021),
                 ("Writer", "Greta Holloway"), ("Penciller", "Yuki Brandt"), ("Publisher", "Tin Roof Comics"), ("Genre", "Adventure"), ("PageCount", len(numbers))]
        with tempfile.TemporaryDirectory(dir=build.clips) as scratch:
            pages = [pathlib.Path(scratch, f"{number}.jpg") for number in numbers]
            for number, page in zip(numbers, pages):
                picture(page, 1200, 1800, number + 4, f"Page {number}")
            formats.write_comic(folder / "Captain Barnacle #1 (2021).cbz", pages, element("ComicInfo", facts))

    for book in (epub, pdf, comic):
        build.run(book)


def make(data):
    media = data / "media"
    marker, done = media / "generated-by-start.py", media / "done"
    if done.exists() and done.read_text() == str(VERSION):
        return
    if media.exists() and not marker.exists():
        sys.exit(f"{media} already exists and was not made by this script")
    shutil.rmtree(media, ignore_errors=True)
    media.mkdir(parents=True)
    marker.touch()
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        build = Builder(data, pool)
        clips = make_clips(build)
        make_movies(build, clips)
        make_shows(build, clips)
        make_music(build)
        make_photos(build)
        make_books(build)
        for seed, name in enumerate(CAST + CREW):
            build.run(picture, media / "people" / f"{name}.jpg", 600, 900, seed, name)
        for job in build.jobs:
            job.result()
    done.write_text(str(VERSION))
