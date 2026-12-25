#!/usr/bin/env python3
import math, pathlib, sys, tempfile, unittest
from unittest import mock

sys.dont_write_bytecode = True
import make_icons
from make_icons import ABOVE_NAME, COLOURS, SHAPE, SIZE, flatten, move


class Shape(unittest.TestCase):
    def test_no_launcher_cuts_off_a_fin(self):
        # Android promises to show this much of the middle of an icon, whatever shape it gives it.
        safe = SIZE / 2 * 66 / 72
        for place in ({}, ABOVE_NAME):
            water = flatten(move(SHAPE.edges["frontWave"], **place))
            for name, fin in SHAPE.fins.items():
                for point in flatten(move(fin[:-1], **place)):
                    if point[1] < make_icons.find_height(water, point[0]):
                        self.assertLess(math.dist(point, (SIZE / 2, SIZE / 2)), safe, name)

    def test_the_waves_go_on_as_they_are_where_a_launcher_moves_them(self):
        for name in SHAPE.edges:
            line = flatten(SHAPE.wave(name, repeats=1)[:-3])
            steps = [(bottom - top) / (right - left) for (left, top), (right, bottom) in zip(line, line[1:])]
            self.assertLess(max(abs(after - before) for before, after in zip(steps, steps[1:])), 0.05, name)

    def test_parts_of_one_colour_stay_apart(self):
        fins = [flatten(make_icons.read_path(part)[:-1]) for part in make_icons.draw_one_colour()[:3]]
        for outer, inner in zip(fins, fins[1:]):
            clearance = min(math.dist(here, there) for here in outer for there in inner)
            self.assertAlmostEqual(clearance, make_icons.GAP, delta=1)


class Check(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        client = self.root / "apps/client"
        places = {"ROOT": self.root, "CLIENT": client, "RESOURCES": client / "android/app/src/main/res"}
        for change in (
            mock.patch.multiple(make_icons, **places),
            # Every other program would draw something else, and here it is not about that.
            mock.patch.object(make_icons, "draw", lambda svg, size: make_icons.sign(svg, size)),
        ):
            change.start()
            self.addCleanup(change.stop)
        make_icons.make()

    def assert_old(self, *names):
        self.assertEqual({file.name for file in make_icons.check()}, set(names))

    def test_is_content_with_what_was_just_made(self):
        self.assert_old()

    def test_finds_a_file_that_somebody_changed_or_took_away(self):
        (self.root / "docs/icon.svg").write_text("<svg/>")
        (self.root / "apps/client/lib/app_icon.dart").unlink()

        self.assert_old("icon.svg", "app_icon.dart")

    def test_finds_every_file_with_a_colour_that_has_changed(self):
        with mock.patch.dict(COLOURS, moonlight=COLOURS["moonlight"] | {"smallFin": "#000000"}):
            self.assert_old(
                "moonlight.svg", "moonlight.ico", "icon_moonlight.xml", "banner_moonlight.xml", "icon.json", "app_icon.dart"
            )

    def test_finds_and_removes_what_a_colour_left_behind(self):
        left = self.root / "apps/client/windows/runner/icons/grey.ico"
        left.write_text("")
        self.assert_old("grey.ico")

        make_icons.make()

        self.assertFalse(left.exists())


if __name__ == "__main__":
    unittest.main()
