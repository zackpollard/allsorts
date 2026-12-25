#!/usr/bin/env python3
"""Checks what tool/describe_release.py writes about a release."""
import pathlib, sys, tempfile, unittest

sys.dont_write_bytecode = True  # Keeps the source folder clean.
import describe_release

TEXT = """# What is new

## 0.10.0

Films start sooner.
Channels too.

## 0.1.0

The first one.
"""


class News(unittest.TestCase):
    def test_is_what_stands_below_the_version_in_one_line(self):
        self.assertEqual(describe_release.find_news(TEXT, "0.10.0"), "Films start sooner. Channels too.")
        self.assertEqual(describe_release.find_news(TEXT, "0.1.0"), "The first one.")

    def test_is_nothing_for_a_version_that_is_not_there(self):
        self.assertEqual(describe_release.find_news(TEXT, "0.1"), "")

    def test_is_refused_when_nobody_would_read_all_of_it(self):
        with self.assertRaisesRegex(ValueError, "281 letters"):
            describe_release.find_news("## 1.0.0\n" + "a" * 281, "1.0.0")

    def test_of_this_repository_can_be_read(self):
        text = describe_release.NEWS.read_text()
        versions = [line[3:] for line in text.splitlines() if line.startswith("## ")]

        self.assertTrue(all(describe_release.find_news(text, version) for version in versions))


class Description(unittest.TestCase):
    def test_has_every_package_of_the_version_and_nothing_else(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = pathlib.Path(folder)
            for name in ("everyfin-0.2.0.apk", "everyfin-0.2.0-x86_64.AppImage", "everyfin-0.1.0.apk", "everyfin.apk"):
                (folder / name).write_bytes(b"abc")

            self.assertEqual(
                describe_release.describe(folder, "0.2.0", "News."),
                {
                    "version": "0.2.0",
                    "news": "News.",
                    "files": {
                        name: {"size": 3, "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}
                        for name in ("everyfin-0.2.0-x86_64.AppImage", "everyfin-0.2.0.apk")
                    },
                },
            )

    def test_is_refused_without_packages(self):
        with tempfile.TemporaryDirectory() as folder, self.assertRaisesRegex(ValueError, "No package"):
            describe_release.describe(pathlib.Path(folder), "0.2.0", "")


if __name__ == "__main__":
    unittest.main()
