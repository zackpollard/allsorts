#!/usr/bin/env python3
"""Checks how measure_android.py reads what a device says and which films it picks, and that android.sh keeps to the device
it was given. Needs no device."""
import argparse, contextlib, io, itertools, json, os, pathlib, subprocess, sys, tempfile, time, unittest
from unittest import mock

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import measure_android as measure

TOOL = pathlib.Path(__file__).with_name("android.sh")
APP = "io.github.zackpollard.allsorts.dev"

LAYERS = f"""presentToPresent histogram is as below:
0ms=0 16ms=9
layerName = 1a SurfaceView[{APP}/x.MainActivity](BLAST)#212
packageName =
totalFrames = 120
droppedFrames = 0
averageFPS = 23.890
present2present histogram is as below:
0ms=0 33ms=60 50ms=57 66ms=2 150ms=1 1000ms=0
latch2present histogram is as below:
0ms=0 1ms=6
layerName = 2b SurfaceView[{APP}/x.MainActivity](BLAST)#206
totalFrames = 3
averageFPS = 1.0
present2present histogram is as below:
500ms=2
"""

DECODERS = """
Decoder infos by media types:

Media type 'audio/eac3':
  Decoder "OMX.maker.eac3" supports
    attributes: 0xa: [
      encoder: 0,
      software-only: 0,
      hw-accelerated: 1 ]
    profile/levels: []
    details: AMessage(what = 0x00000000) = {
        string max-channel-count = "16"

Media type 'video/avc':
  Decoder "c2.android.avc.decoder" supports
    attributes: 0x4: [
      software-only: 1,
    profile/levels: [
          1/65536 (Baseline/5.2),
          8/65536 (High/5.2) ]
    colors: [
      0x7f000789 (Surface) ]
    details: AMessage(what = 0x00000000) = {
        string size-range = "96x96-4080x4080"

Media type 'video/avc':
  Encoder "c2.android.avc.encoder" supports
    attributes: 0x5: [
"""


def fail(error):
    raise error


def new_film(name, video, sound=None, seconds=12):
    sounds = [{"Type": "Audio", "Codec": "aac"}, {"Type": "Audio", "IsDefault": True, **sound}] if sound else []
    return {"Name": name, "RunTimeTicks": seconds * 10**7, "MediaSources": [{"MediaStreams": [{"Type": "Video", **video}, *sounds]}]}


class Reading(unittest.TestCase):
    def test_finds_the_film_among_the_layers_and_what_it_left_out(self):
        film = measure.find_film(measure.read_layers(LAYERS))

        self.assertEqual((film["pictures"], film["rate"]), (120, 23.89))
        self.assertEqual(film["gaps"], {"33": 60, "50": 57, "66": 2, "150": 1})
        # Of 24 pictures a second on a screen with 60, each stays for 33 or 50 ms.
        self.assertEqual(measure.count_late(film, 24), 3)
        self.assertIsNone(measure.find_film(measure.read_layers("")))

    def test_lists_decoders_and_no_encoders(self):
        self.assertEqual(measure.read_decoders(DECODERS), [
            "audio/eac3  OMX.maker.eac3  the chip, 16 channels",
            "video/avc  c2.android.avc.decoder  the processor, up to 4080x4080, Baseline/5.2 High/5.2",
        ])

    def test_reads_how_the_screen_is_driven(self):
        said = "supportedModes [{id=1, width=1920, height=1080, fps=60.000004}, {id=2, width=3840, height=2160, fps=23.976}], mSupportedHdrTypes=[1, 2, 3]\n mActiveModeId=2"

        self.assertEqual(measure.read_screen(said), {
            "mode": "3840x2160 at 24", "modes": ["1920x1080 at 60", "3840x2160 at 24"], "hdr": ["Dolby Vision", "HDR10", "HLG"],
        })

    def test_reads_the_colours_of_the_film(self):
        for said, colours in (
            ("+ name:1a SurfaceView[x]#2, id:289, dataspace: 0x10c40000, compressed: 0", "ordinary"),
            ("+ name:1a SurfaceView[x]#2, id:289, dataspace: 0x9c60000, compressed: 0", "HDR10"),
            ("+ name:1a SurfaceView[x]#2, id:289, dataspace: 0xa060000, compressed: 0", "HLG"),
            ("dataspace=BT2020 SMPTE 2084 Limited range, size=…", "HDR10"),
            ("dataspace=BT2020 HLG Full range, size=…", "HLG"),
            ("dataspace=V0_SRGB, size=…", "ordinary"),
        ):
            with self.subTest(said):
                self.assertEqual(measure.read_colours(said), colours)

    def test_reads_what_is_sent_to_the_loudspeakers(self):
        said = """Output thread 0x1, name AudioOut_D:
  Standby: yes
  HAL format: 0x1 (AUDIO_FORMAT_PCM_16_BIT)
Output thread 0x2, name AudioOut_1D:
  Standby: no
  HAL format: 0xa000000 (AUDIO_FORMAT_E_AC3)
  Output devices: 0x400 (AUDIO_DEVICE_OUT_HDMI)
"""

        self.assertEqual(measure.read_sound(said), "E AC3 to HDMI")
        self.assertEqual(measure.read_sound(said.replace("no", "yes")), "nothing")

    def test_lists_what_each_output_names(self):
        older = """- Available output devices:
  Device 1:
  - id:  2
  - type: AUDIO_DEVICE_OUT_SPEAKER
  - Profiles:
  Device 2:
  - type: AUDIO_DEVICE_OUT_HDMI_ARC
  - Profiles:
      Profile 0:
          - format: AUDIO_FORMAT_PCM_16_BIT
          - sampling rates:48000
      Profile 1:
          - format: AUDIO_FORMAT_E_AC3
- Available input devices:
  - type: AUDIO_DEVICE_IN_HDMI
          - format: AUDIO_FORMAT_AAC
"""
        newer = """ Available output devices (2):
  1. Port ID: 2; "Speaker"; {AUDIO_DEVICE_OUT_SPEAKER, @:}
   - Profiles (1):
      1. ""; [dynamic format][dynamic channels][dynamic rates]; AUDIO_FORMAT_DEFAULT (0x0)
  2. Port ID: 9; "HDMI"; {AUDIO_DEVICE_OUT_HDMI_ARC, @:}
   - Profiles (3):
      1. ""; AUDIO_FORMAT_PCM_16_BIT (0x1)
      2. ""; AUDIO_FORMAT_E_AC3 (0xa000000)
      3. ""; AUDIO_FORMAT_E_AC3 (0xa000000)

 Available input devices (1):
  1. Port ID: 8; "Built-In Mic"; {AUDIO_DEVICE_IN_BUILTIN_MIC, @:bottom}
      1. ""; AUDIO_FORMAT_AAC (0x1)
"""

        for said in (older, newer):
            self.assertEqual(measure.read_outputs(said), {"SPEAKER": [], "HDMI ARC": ["PCM 16 BIT", "E AC3"]})
        self.assertEqual(measure.read_outputs("nothing of the kind"), {})

    def test_reads_what_flutter_draws_with(self):
        for said, drawer in (
            ("I flutter : [IMPORTANT:x.cc(105)] Using the Impeller rendering backend (Vulkan).", "Vulkan"),
            ("Using the Impeller rendering backend (Vulkan).\nUsing the Impeller rendering backend (OpenGLES).", "OpenGLES"),
            ("Using the Impeller rendering backend (Vulkan).\nopted out of Impeller", "opted out of Impeller"),
            ("", None),
        ):
            with self.subTest(said):
                self.assertEqual(measure.read_drawer(said), drawer)

    def test_reads_how_loud_the_output_in_use_is(self):
        said = """- STREAM_RING:
   Muted: true
   Current: 2 (speaker): 3
- STREAM_MUSIC:
   Muted: false
   Max: 60
   Current: 2 (speaker): 20, 400 (hdmi): 15, 40000000 (default): 4
   Devices: hdmi(1024)
- STREAM_ALARM:
   Current: 2 (speaker): 7
   Devices: speaker
"""

        self.assertEqual(measure.read_volume(said), 15)
        self.assertEqual(measure.read_volume(said.replace("400 (hdmi): 15, ", "")), 4)
        self.assertEqual(measure.read_volume(said.replace("Muted: false", "Muted: true")), 0)
        self.assertEqual(measure.read_volume("- STREAM_MUSIC:\n   Devices: hdmi\n"), 0)
        self.assertEqual(measure.read_volume("nothing of the kind"), 0)

    def test_reads_which_key_went_down(self):
        for said, key in (
            ("/dev/input/event3: EV_KEY       KEY_VOLUMEUP         DOWN", "KEY_VOLUMEUP"),
            ("/dev/input/event3: EV_KEY       0246                 DOWN", "0246"),
            ("/dev/input/event3: EV_KEY       KEY_VOLUMEUP         UP", None),
            ("/dev/input/event3: EV_SYN       SYN_REPORT           00000000", None),
            ('  name:     "KEYDOWN remote"', None),
        ):
            with self.subTest(said):
                self.assertEqual(measure.read_key(said), key)


class Films(unittest.TestCase):
    def test_takes_as_few_as_show_every_kind(self):
        hdr, ordinary = {"Codec": "hevc", "VideoRangeType": "HDR10", "BitDepth": 10}, {"Codec": "h264", "VideoRangeType": "SDR"}
        films = [
            new_film("first", ordinary, {"Codec": "eac3"}),
            new_film("the same again", ordinary, {"Codec": "eac3"}),
            new_film("another sound", ordinary, {"Codec": "dts"}),
            new_film("another picture", hdr, {"Codec": "dts"}),
            new_film("too short", {"Codec": "av1"}, seconds=2),
            new_film("nobody knows what", {"VideoRangeType": "DOVI"}),
        ]

        self.assertEqual([film["Name"] for film, *_ in measure.choose_films(films)], ["first", "another sound", "another picture"])

    def test_leaves_out_what_was_seen_on_another_server(self):
        film = new_film("first", {"Codec": "h264", "VideoRangeType": "SDR"})

        self.assertEqual(measure.choose_films([film], {"h264 SDR 8 bit", "none"}), [])

    def test_goes_from_one_heavy_film_to_the_next(self):
        streams = {"small": {"BitRate": 9}, "large": {"Width": 3840, "BitRate": 5}, "larger": {"Width": 3840, "BitRate": 6}, "vision": {"Width": 1920, "VideoRangeType": "DOVI"}}

        chosen = [name for name, _ in measure.choose_heavy_films(list(streams.items()))]

        self.assertEqual(chosen, ["vision", "larger", "large", "small", "vision", "larger"])
        with self.assertRaisesRegex(RuntimeError, "two films"):
            measure.choose_heavy_films([("alone", {})])

    def test_counts_whole_pictures(self):
        self.assertEqual(measure.find_rate({"AverageFrameRate": 25, "RealFrameRate": 50}), 25)
        self.assertEqual(measure.find_rate({}), 24)

    def test_names_what_a_decoder_and_a_screen_go_by(self):
        stream = {"Codec": "hevc", "VideoRangeType": "DOVIWithHDR10", "DvProfile": 8, "BitDepth": 10, "Width": 3840}

        self.assertEqual(measure.describe_video(stream), "hevc DOVIWithHDR10 profile 8 10 bit 4K")


class Channels(unittest.TestCase):
    def test_takes_one_of_each_kind_and_those_in_halves_first(self):
        channels = [{"Name": channel.name} | ({"Number": channel.number} if channel.number else {}) for channel in measure.live_tv.CHANNELS]

        chosen = measure.choose_channels([{"Name": "Not from here", "Number": "5000"}, *channels])

        self.assertEqual([kind for _, kind in chosen][:2], ["576i MPEG-2", "1080i MPEG-2"])
        self.assertEqual({kind for _, kind in chosen}, set(measure.live_tv.FORMATS))
        self.assertEqual([channel["Name"] for channel, kind in chosen if kind == "1080p"], ["Harbour One"])


class Table(unittest.TestCase):
    def test_takes_the_middle_of_what_there_is(self):
        self.assertEqual(measure.find_middles([{"a": 1, "b": None}, {"a": 4, "b": 2}, {}]), {"a": 2.5, "b": 2})
        self.assertEqual(measure.find_middles([{"a": None}]), {"a": None})

    def test_shows_nothing_for_what_is_missing(self):
        self.assertEqual([measure.write_number(value) for value in (None, 0, 1.5, 104.5)], [None, "0", "1.5", "104"])
        self.assertEqual(measure.draw_table([{"": "a", "b": None}, {"": "c", "b": 1}]), ["|  | b |", "| --- | --- |", "| a |  |", "| c | 1 |"])


class Player:
    """An app that shows one thing after the other, and a server that is told what it knew."""

    person, address = None, "192.168.1.20"

    def __init__(self, *shown):
        self.shown, self.done, self.phase, self.pressed = list(shown), [], "playing", []
        self.method = "DirectPlay"

    def do(self, name, value=""):
        if name == "info":
            return {"phase": self.phase, "playing": self.shown[0], "method": self.method}
        if name == "heard":
            return {"keys": self.pressed}
        self.done.append(value)
        if value == "next":
            self.shown.pop(0)
        return {}

    def rest(self):
        return {"moving": 400}

    def find_front(self):
        return APP

    def forget(self, film):
        self.done.append(f"forget {film['Id']}")


class Playing(unittest.TestCase):
    def play(self, *shown):
        with tempfile.TemporaryDirectory() as folder:
            evening = measure.Evening(Player(*shown), pathlib.Path(folder), [], times=1, parts=())
        evening.app = evening.tour = evening.device
        return evening

    def enter(self, *said, answer=None):
        """Returns how often it signed in, after the app said these things of itself, one after the other."""
        evening, now = self.play(), [0]
        evening.servers = [("folder", mock.Mock(id="here", state={"url": "http://127.0.0.1:18096"}))]
        evening.device = mock.Mock(host="192.168.1.20")
        evening.app = mock.Mock(**{"do.side_effect": itertools.chain(said, itertools.repeat(said[-1]))})
        with mock.patch.multiple(time, monotonic=lambda: now[0], sleep=lambda seconds: now.append(now.pop() + seconds)):
            with mock.patch.object(measure.bridge, "signin", return_value=json.dumps(answer or {})) as signin, mock.patch.object(measure.tour, "Tour"):
                evening.enter(0)
        return signin.call_count

    def test_signs_in_only_where_nobody_is(self):
        self.assertEqual(self.enter({"server": "here"}), 0)
        self.assertEqual(self.enter({"server": None}, {"server": "here"}), 1)
        self.assertEqual(self.enter({"server": "another"}, {"server": "another"}, {"server": "here"}), 1)

    def test_waits_for_an_app_that_shows_nothing_yet(self):
        self.assertEqual(self.enter({"focus": "null"}, {"focus": "null"}, {"server": "here"}), 0)

    def test_loses_only_one_part_when_it_cannot_sign_in(self):
        for said, answer in (({"server": None}, {"error": "no"}), ({"server": "another"}, None)):
            with self.subTest(said), self.assertRaises(RuntimeError):
                self.enter(said, answer=answer)

    def test_skips_what_leads_up_to_a_film(self):
        evening = self.play("intro", "film")

        with evening.playing({"Id": "film"}) as answer:
            self.assertEqual(answer, {"moving": 400})
        self.assertEqual(evening.app.done, ["home", "film", "select", "next", "stop", "forget film"])

    def test_can_be_heard_while_a_channel_tunes_in(self):
        """That takes many seconds, and the app hears nothing else while it says how long something took."""
        evening, asked, phases = self.play(), [], iter(["loading", "loading"])
        evening.app.do = lambda name, value="": asked.append(name) or {"keys": [], "phase": next(phases, "playing") if name == "info" else None, "playing": "channel"}
        evening.app.rest = lambda: asked.append("times")

        with mock.patch.object(time, "sleep"), evening.tuned("channel"):
            asked.append("it plays")

        self.assertEqual(asked, ["heard", "go", "open", "info", "info", "info", "info", "times", "it plays", "key", "times"])

    def test_asks_nothing_of_an_app_that_somebody_closed(self):
        evening = self.play("film")

        with self.assertRaises(measure.InUse), evening.playing({"Id": "film"}):
            raise measure.InUse
        self.assertEqual(evening.app.done, ["home", "film", "select", "forget film"])

    def test_goes_on_with_the_next_when_one_does_not_start(self):
        evening = self.play("intro", "another")

        def watch():
            with evening.playing({"Id": "film"}):
                self.fail("It is not on")

        with contextlib.redirect_stdout(None), contextlib.redirect_stderr(None), mock.patch.object(measure, "MOST_WAITED", 0):
            evening.attempt("film", watch)

        self.assertEqual(evening.wrong, ["film: did not start (playing)"])
        self.assertEqual(evening.app.done[-2:], ["stop", "forget film"])

    def test_goes_on_after_a_film_that_does_not_come(self):
        evening = self.play("a", "b", "stuck", "b")
        evening.tour.server = mock.Mock(**{"ask.return_value": {"Id": "playlist"}})
        evening.enter = evening.note = lambda *_: None
        evening.count_pictures = lambda: {"layers": []}
        evening.played = {0: [], 2: [({"Id": name, "Name": name}, {"Codec": "hevc", "Width": 3840}) for name in "ab"]}

        with contextlib.redirect_stdout(None), mock.patch.multiple(measure, MOST_WAITED=0, NEXT_TIMES=3):
            evening.next()

        self.assertEqual([(seen["film"], seen["played"]) for seen in evening.next_seen], [("b", "DirectPlay"), ("a", "did not start (playing)"), ("b", "DirectPlay")])
        self.assertEqual(evening.app.done, ["home", "playlist", "select", "next", "next", "next", "stop", "forget a", "forget b", "forget a", "forget b"])
        self.assertEqual(evening.server.ask.call_args_list[0].args[1]["Ids"], ["a", "b", "a", "b"])
        self.assertEqual(evening.server.ask.call_args, mock.call("/Items/playlist", method="DELETE"))

    def test_takes_no_film_for_the_ways_of_drawing_that_is_converted(self):
        def new_choice(name, codec, rate, sound="aac"):
            film = {**new_film(name, {"Codec": codec, "BitRate": rate}, {"Codec": sound}), "Id": name}
            return film, *measure.read_film(film)

        evening = self.play("large")
        evening.list_films = lambda: [
            new_choice("large", "hevc", 9), new_choice("small", "h264", 1), new_choice("medium", "h264", 5), new_choice("loud", "h264", 7, "truehd"),
        ]

        self.assertEqual(evening.find_hardest_film()[0]["Id"], "large")
        evening.app.method = "Transcode"
        self.assertEqual(evening.find_hardest_film()[0]["Id"], "medium")
        self.assertEqual(evening.app.done[-1], "forget large")

    def test_keeps_what_it_has_seen_of_the_ways_of_drawing(self):
        def draw(way, notes, watched, film, video):
            if way == "texture":
                raise ConnectionResetError("away")
            if way == "texture, old":
                raise measure.InUse
            watched.append({"memory": 100})

        evening = self.play("film")
        evening.enter = lambda index: None
        evening.find_hardest_film = lambda: ({"Name": "film"}, {"Codec": "h264"})
        evening.draw, evening.note = draw, lambda what, found: None

        with contextlib.redirect_stdout(None), contextlib.redirect_stderr(None), self.assertRaises(measure.InUse):
            evening.drawing()

        self.assertEqual({way: found.get("memory") for way, found in evening.ways.items()}, {"surface": 100, "texture": None, "surface, old": 100, "texture, old": None})
        self.assertIn("texture: away", evening.wrong)

    def test_goes_on_with_the_next_server_when_one_is_away(self):
        evening, asked = self.play(), []

        def watch_all(index):
            asked.append(index)
            raise ConnectionResetError("away")

        evening.servers = [("one", None), ("two", None)]
        evening.watch_all = watch_all

        with contextlib.redirect_stdout(None), contextlib.redirect_stderr(None):
            evening.films()

        self.assertEqual((asked, evening.wrong), ([0, 1], ["films of one: away", "films of two: away"]))

    def test_gives_the_time_that_is_left_over_to_the_next(self):
        evening, now, given = self.play(), [0], {}

        def do(name, minutes):
            given[name] = (evening.until - now[0]) / 60
            now[0] += minutes * 60

        evening.ahead = ["quick", "slow", "last"]
        evening.quick, evening.slow, evening.last = (lambda: do("quick", 1)), (lambda: do("slow", 99)), (lambda: do("last", 0))
        with mock.patch.object(measure, "PARTS", {"quick": 5, "slow": 10, "left out": 3, "last": 2}), mock.patch.object(time, "monotonic", lambda: now[0]):
            evening.go_through()

        self.assertEqual(given, {"quick": 8, "slow": 17, "last": -80})

    def test_begins_nothing_when_its_time_is_over(self):
        evening = self.play()

        self.assertEqual(list(evening.in_time("films", "abc")), ["a", "b", "c"])
        evening.until = time.monotonic() - 1
        self.assertEqual(list(evening.in_time("films", "abc")), [])
        self.assertIn("- 3 of 3 films", evening.sum_up())

    def test_says_which_film_never_got_further(self):
        evening = self.play("film")
        evening.app.phase = "loading"

        with mock.patch.object(measure, "MOST_WAITED", 0), self.assertRaisesRegex(RuntimeError, "loading"):
            evening.play({"Id": "film"})

    def test_records_what_nobody_else_does_and_leaves_nothing_of_it(self):
        asked = []

        def ask(path, body=None, method=None, **query):
            asked.append((method, path, query.get("programId") or body))
            return {
                "/LiveTv/Programs": {"Items": [{"Id": "short", "EndDate": "11:00"}, {"Id": "long", "EndDate": "12:00"}, {"Id": "taken", "EndDate": "13:00", "TimerId": "theirs"}]},
                "/LiveTv/Timers/Defaults": "a timer for it",
                "/LiveTv/Timers": {"Items": [{"Id": "theirs", "ProgramId": "taken"}, {"Id": "ours", "ProgramId": "long"}]},
                "/LiveTv/Recordings": {"Items": [{"Id": "their recording", "TimerId": "theirs"}, {"Id": "our recording", "TimerId": "ours"}]},
            }.get(path)

        evening = self.play()
        evening.tour = mock.Mock(**{"server.ask": ask})
        with mock.patch.object(measure, "END_SECONDS", 0), self.assertRaises(measure.InUse), evening.recording() as find:
            self.assertEqual(find(), "our recording")
            raise measure.InUse

        self.assertIn((None, "/LiveTv/Timers/Defaults", "long"), asked)
        self.assertIn((None, "/LiveTv/Timers", "a timer for it"), asked)
        self.assertEqual([path for method, path, _ in asked if method == "DELETE"], ["/LiveTv/Timers/ours", "/Items/our recording"])

    def test_asks_about_combs_only_where_the_device_had_to_do_with_them(self):
        evening = self.play()
        evening.channels_seen = [
            {"channel": "7 a", "kind": "576i MPEG-2", "picture": "converted"},
            {"channel": "8 b", "kind": "1080i MPEG-2", "picture": "as it was sent"},
            {"channel": "1 c", "kind": "1080p", "picture": "as it was sent"},
        ]

        self.assertTrue(next(evening.ask_people()).endswith("on: 8 b?"))

    def test_says_how_long_music_stayed(self):
        for wakefulness, phase, said in (
            ("Awake", "playing", "After 20 min the app was still on the screen and played."),
            ("Dreaming", "playing", "After 0 min the device was dreaming."),
            ("Awake", None, "After 0 min the music was gone."),
        ):
            with self.subTest(said):
                evening, now = self.play("song"), [0]
                evening.device.wakefulness, evening.app.phase = wakefulness, phase
                with mock.patch.multiple(time, monotonic=lambda: now[0], sleep=lambda seconds: now.append(now.pop() + seconds)):
                    self.assertEqual(evening.listen(), said)

    def test_waits_for_the_next_song(self):
        evening, now, phases = self.play("song"), [0], itertools.chain(["loading"], itertools.repeat("playing"))
        evening.device.wakefulness = "Awake"

        with mock.patch.multiple(time, monotonic=lambda: now[0], sleep=lambda seconds: now.append(now.pop() + seconds)):
            with mock.patch.object(Player, "phase", property(lambda _: next(phases)), create=True):
                self.assertTrue(evening.listen().startswith("After 20 min"))

    def test_says_when_music_shows_nothing_of_the_screensaver(self):
        evening = self.play()

        for milliseconds, end in (("300000\n", "after 5 min."), ("1800000\n", "after 30 min, so this shows nothing."), ("null\n", "does not say when its screensaver begins.")):
            evening.device.ask = lambda line: milliseconds
            self.assertTrue(evening.describe_screensaver().endswith(end), evening.describe_screensaver())

    def test_ends_when_somebody_wants_the_device(self):
        evening = self.play("film")
        evening.device.find_front = lambda: "com.example.another"

        with self.assertRaises(measure.InUse):
            evening.attempt("film", evening.check_here)

    def test_ends_when_a_key_came_that_the_device_did_not_tell_of(self):
        evening = self.play("film")
        evening.check_here()
        evening.app.pressed = ["Arrow Right", "Select"]

        with self.assertRaisesRegex(measure.InUse, "^Somebody pressed Arrow Right, Select$"):
            evening.attempt("film", evening.check_here)

    def test_never_puts_the_app_in_front_of_something_else(self):
        for name, begin in (("drawing", lambda evening: evening.draw("surface", None, [], {}, {})), ("away", lambda evening: evening.away())):
            with self.subTest(name):
                evening = self.play("film")
                evening.device.find_front = lambda: "com.example.another"

                with self.assertRaises(measure.InUse):
                    begin(evening)

                self.assertEqual(evening.device.done, [])

    def test_asks_about_hdr_only_where_the_device_showed_it(self):
        evening = self.play()
        evening.films_seen = [
            {"film": "own", "video": "hevc DOVIWithSDR profile 8 10 bit 4K", "played": "DirectPlay", "sound out": "E AC3 to HDMI"},
            {"film": "ordinary", "video": "h264 SDR 8 bit", "played": "DirectPlay", "sound out": "PCM 16 BIT to HDMI"},
            {"film": "converted", "video": "hevc HDR10 10 bit 4K", "played": "Transcode", "sound out": "nothing"},
        ]

        hdr, sound, *_ = evening.ask_people()

        self.assertTrue(hdr.endswith("with: own?"), hdr)
        self.assertTrue(sound.endswith("with: own?"), sound)


PROGRAM = """#!/bin/sh
echo "$(basename "$0") $*" >> "$FOLDER/asked"
case "$(basename "$0") $*" in
  "dumpsys audio") cat "$FOLDER/loud" ;;
  "cmd audio set-volume 3 "*) printf -- '- STREAM_MUSIC:\\n   Current: 2 (speaker): %s\\n   Devices: speaker\\n' "$4" > "$FOLDER/loud" ;;
  getevent*) cat "$FOLDER/keys"; exec sleep 5 ;;
esac
"""


class Pretended:
    """A device with the shell of this PC, and with programs that only write down what they were asked for."""

    address, ip, wakefulness = "192.168.1.20", "192.168.1.20", "Asleep"

    def __init__(self, folder, keys="add device 1: /dev/input/event0\n"):
        self.folder, self.opened = folder, []
        self.env = {"FOLDER": str(folder), "PATH": f"{folder}:{os.environ['PATH']}"}
        for name in ("am", "cmd", "dumpsys", "getevent", "input", "media"):
            (folder / name).write_text(PROGRAM)
            (folder / name).chmod(0o755)
        (folder / "keys").write_text(keys)
        self.ask("cmd audio set-volume 3 20")
        (folder / "asked").unlink()

    def open(self, line, *_):
        self.opened.append(subprocess.Popen(["sh", "-c", line], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True))
        return self.opened[-1]

    def ask(self, line):
        return subprocess.run(["sh", "-c", line], env=self.env, stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout

    def do(self, *words):
        return ""

    def check_free(self):
        pass

    @property
    def asked(self):
        return (self.folder / "asked").read_text().splitlines()


class Leaving(unittest.TestCase):
    """Whatever became of the device, what the evening found is kept."""

    def setUp(self):
        self.parts = []
        self.folder = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(contextlib.redirect_stdout(None))

    def run_evening(self, device, part, **options):
        """Returns the table, and whether the bridge was ended."""
        evening = mock.Mock(**{"sum_up.return_value": "# what it found", "go_through.side_effect": part})
        return self.run_program(device, lambda *_, parts: (self.parts.extend(parts), evening)[1], **options)

    def run_program(self, device, new_evening=measure.Evening, **options):
        bridge = mock.Mock()
        with mock.patch.multiple(measure, Device=lambda address: device, Evening=new_evening, serve=lambda *_: bridge, START_SECONDS=0):
            try:
                measure.run(argparse.Namespace(**{"address": device.address, "folder": self.folder, "servers": [], "times": 1, "package": None, "only": None, "aloud": False} | options))
                self.ended = None
            except SystemExit as end:
                self.ended = end.code
        return (self.folder / "table.md").read_text(), bridge.terminate.called

    def test_says_in_the_table_that_it_was_broken_off(self):
        for error, reason in ((measure.InUse("Somebody pressed KEY_LEFT"), "Somebody pressed KEY_LEFT"), (SystemExit("On another server"), "On another server"), (KeyboardInterrupt(), "KeyboardInterrupt")):
            with self.subTest(reason), mock.patch.multiple(measure.Evening, look=lambda _: None, films=lambda _: fail(error)):
                with contextlib.suppress(KeyboardInterrupt):
                    self.run_program(Pretended(self.folder), only={"look", "films", "away"})
                    self.assertIn(reason, self.ended)

                self.assertIn(f"## Broken off\n- {reason}\n- Not done, or not to its end: films, away\n", (self.folder / "table.md").read_text())

    def test_says_in_the_table_that_the_app_could_not_be_installed(self):
        device = Pretended(self.folder)
        device.do = lambda *words: fail(RuntimeError("no room")) if words[0] == "install" else ""

        with self.assertRaisesRegex(RuntimeError, "no room"):
            self.run_program(device, package="app.apk", only={"next"})

        self.assertIn("## Broken off\n- no room\n- Not done, or not to its end: next\n", (self.folder / "table.md").read_text())

    def test_says_nothing_of_that_when_it_came_to_its_end(self):
        with mock.patch.object(measure.Evening, "look", lambda _: None):
            table, _ = self.run_program(Pretended(self.folder), only={"look"})

        self.assertNotIn("Broken off", table)
        self.assertIsNone(self.ended)

    def test_is_quiet_and_puts_everything_back(self):
        device, heard = Pretended(self.folder), []

        self.assertEqual(self.run_evening(device, lambda: heard.append(measure.read_volume(device.ask("dumpsys audio")))), ("# what it found", True))
        self.assertEqual((heard, measure.read_volume(device.ask("dumpsys audio"))), ([0], 20))
        self.assertIn(f"am force-stop {APP}", device.asked)
        self.assertIn("input keyevent KEYCODE_SLEEP", device.asked)

    def test_plays_music_only_when_asked(self):
        for only, parts in ((None, ["look", "live", "films", "next", "drawing", "away"]), ({"music", "look"}, ["look", "music"])):
            with self.subTest(only):
                self.parts.clear()
                self.run_evening(Pretended(self.folder), lambda: None, only=only)

                self.assertEqual(self.parts, parts)

    def test_leaves_the_volume_alone_when_asked(self):
        device = Pretended(self.folder)

        self.run_evening(device, lambda: None, aloud=True)

        self.assertFalse([line for line in device.asked if "volume" in line])

    def test_lets_a_device_stay_on_that_was_on(self):
        device = Pretended(self.folder)
        device.wakefulness = "Awake"

        self.run_evening(device, lambda: None)

        self.assertNotIn("input keyevent KEYCODE_SLEEP", device.asked)

    def test_stops_at_once_when_somebody_presses_a_key(self):
        device = Pretended(self.folder, "add device 1: /dev/input/event0\n/dev/input/event0: EV_KEY KEY_LEFT DOWN\n/dev/input/event0: EV_KEY KEY_LEFT DOWN\n")
        began = time.monotonic()

        self.assertEqual(self.run_evening(device, lambda: time.sleep(20)), ("# what it found", True))
        self.assertLess(time.monotonic() - began, 10)
        self.assertIn("Somebody pressed KEY_LEFT", self.ended)
        self.assertIn(f"am force-stop {APP}", device.asked)
        self.assertEqual(measure.read_volume(device.ask("dumpsys audio")), 20)
        self.assertNotIn("input keyevent KEYCODE_SLEEP", device.asked)

    def test_stops_when_nobody_would_hear_the_remote_any_more(self):
        def lose_everything(putting_back, listening):
            putting_back.stdin.close()
            listening.kill()

        for lost, lose in (("the way to the device", lose_everything), ("only what listens", lambda _, listening: listening.kill())):
            with self.subTest(lost):
                device, began = Pretended(self.folder), time.monotonic()

                def go():
                    lose(*device.opened)
                    time.sleep(20)

                self.assertEqual(self.run_evening(device, go), ("# what it found", True))
                self.assertLess(time.monotonic() - began, 10)
                self.assertIn("no longer be heard", self.ended)
                self.assertEqual(measure.read_volume(device.ask("dumpsys audio")), 20)

    def test_goes_on_with_a_device_that_never_told_of_its_remote(self):
        device, said, done = Pretended(self.folder), io.StringIO(), []
        (self.folder / "getevent").write_text("#!/bin/sh\necho sh: getevent: not found\n")

        with contextlib.redirect_stdout(said), mock.patch.multiple(measure, LISTEN_SECONDS=0.1, WAY_SECONDS=0.1):
            self.run_evening(device, lambda: done.append(time.sleep(0.5)))

        self.assertEqual(done, [None])
        self.assertIn("does not say when a key", said.getvalue())

    def test_goes_back_without_this_pc(self):
        device = Pretended(self.folder)

        def lose_the_way():
            device.opened[0].stdin.close()
            device.opened[0].wait()
            raise measure.InUse("The app is gone")

        self.assertEqual(self.run_evening(device, lose_the_way), ("# what it found", True))
        self.assertEqual(measure.read_volume(device.ask("dumpsys audio")), 20)
        self.assertIn("input keyevent KEYCODE_SLEEP", device.asked)

    def test_keeps_the_table_when_the_device_is_gone(self):
        for failure in (RuntimeError("shell: device offline"), subprocess.TimeoutExpired("adb", 180)):
            with self.subTest(failure):
                device, said = Pretended(self.folder), io.StringIO()

                def go():
                    device.ask = mock.Mock(side_effect=failure)

                with contextlib.redirect_stdout(said):
                    self.assertEqual(self.run_evening(device, go), ("# what it found", True))

                self.assertIn("Its volume was at 20.", said.getvalue())

    def test_says_when_a_device_tells_nothing_of_its_remote(self):
        said = io.StringIO()

        with contextlib.redirect_stdout(said), mock.patch.object(measure, "LISTEN_SECONDS", 0.1):
            self.run_evening(Pretended(self.folder, ""), lambda: None)

        self.assertIn("does not say when a key", said.getvalue())


class Keys(unittest.TestCase):
    def test_tells_what_became_of_each(self):
        folder = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        device = Pretended(folder, "add device 1: /dev/input/event0\nevent0: EV_KEY KEY_PROGRAM DOWN\nevent0: EV_KEY KEY_PROGRAM UP\nevent0: EV_KEY 0246 DOWN\n")
        device.find_front = mock.Mock(side_effect=[APP, "com.example.guide"])
        app = mock.Mock(**{"do.side_effect": [{"keys": ["Go Back"]}, {"keys": ["Guide"]}, {"keys": []}]})
        self.enterContext(contextlib.redirect_stdout(None))

        with mock.patch.multiple(measure, Device=lambda address: device, serve=mock.Mock(), START_SECONDS=0, KEY_SECONDS=0, LAST_KEY_SECONDS=0.5), mock.patch.object(measure.tour, "App", lambda: app):
            measure.try_keys(argparse.Namespace(address=device.address, folder=folder, package=None))

        self.assertEqual((folder / "keys.md").read_text().splitlines()[2:], ["| KEY_PROGRAM | Guide | the app |", "| 0246 | nothing | com.example.guide |"])
        self.assertIn(f"am force-stop {APP}", device.asked)
        self.assertEqual(len([line for line in device.asked if line.startswith("am start")]), 1)
        self.assertNotIn("input keyevent KEYCODE_SLEEP", device.asked)


class Ways(unittest.TestCase):
    def test_knows_how_to_reach_a_device_and_how_it_reaches_this_pc(self):
        for address, serial, host in (
            ("192.168.1.20", "192.168.1.20:5555", "192.168.1.20"),
            ("192.168.1.20:4000", "192.168.1.20:4000", "192.168.1.20"),
            # A device of another home, at the end of a way that begins on this PC.
            ("127.0.9.3", "127.0.9.3:5555", "127.0.0.1"),
            ("emulator-5554", "emulator-5554", "127.0.0.1"),
        ):
            with self.subTest(address), mock.patch.object(subprocess, "Popen") as opened:
                device = measure.Device(address)
                device.open("date")

                self.assertEqual((opened.call_args.args[0][2], device.host), (serial, host))


    def test_knows_what_is_on_the_screen(self):
        behind = f"\n  mFocusedApp=ActivityRecord{{52997960 u0 {APP}/x.MainActivity t24}}"
        for focus, front in (
            (f"Window{{134371f u0 {APP}/x.MainActivity}}", APP),
            ("Window{134371f u0 com.example.guide/com.example.guide.Main}", "com.example.guide"),
            ("Window{134371f u0 Volume Dialog}", APP),
            ("null", None),
        ):
            with self.subTest(focus):
                device = measure.Device("192.168.1.20")
                device.ask = lambda line: f"  mCurrentFocus={focus}{behind}"

                self.assertEqual(device.find_front(), front)


class Tool(unittest.TestCase):
    """With an adb that only writes down what it was asked for."""

    def run_tool(self, *words):
        with tempfile.TemporaryDirectory() as folder:
            adb = pathlib.Path(folder, "adb")
            adb.write_text(f'#!/bin/sh\necho "$@" >> "{folder}/asked"\n')
            adb.chmod(0o755)
            tool = subprocess.run([TOOL, *words], env={**os.environ, "PATH": f"{folder}:{os.environ['PATH']}"}, capture_output=True, text=True)
            asked = pathlib.Path(folder, "asked")
            return tool.returncode, asked.read_text().splitlines() if asked.exists() else []

    def test_asks_for_the_address_and_touches_nothing_without_it(self):
        for words in ((), ("start",), ("stop",), ("192.168.1.20",), ("192.168.1.20", "dance"), ("192.168.1.20", "start", "fast"), ("192.168.1.20", "key", "red")):
            with self.subTest(words):
                self.assertEqual(self.run_tool(*words), (2, []))

    def test_only_talks_to_the_device_it_was_given(self):
        for words in (("install", "app.apk"), ("start", "texture", "old"), ("stop",), ("remove",), ("key", "up", "7"), ("log",), ("reverse", "8787"), ("shell", "date")):
            with self.subTest(words):
                code, asked = self.run_tool("192.168.1.20", *words)

                self.assertEqual(code, 0)
                self.assertTrue(asked)
                self.assertTrue(all(line.startswith("-s 192.168.1.20:5555 ") for line in asked), asked)

    def test_connects_to_nothing_else(self):
        self.assertEqual(self.run_tool("192.168.1.20", "connect"), (0, ["connect 192.168.1.20:5555"]))
        self.assertEqual(self.run_tool("emulator-5554", "stop"), (0, [f"-s emulator-5554 shell am force-stop {APP}"]))


if __name__ == "__main__":
    unittest.main()
