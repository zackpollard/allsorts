#!/usr/bin/env python3
"""Checks that the lists of what belongs in a package know every file that comes with the app. Only a release compares them
with real packages, which is late to find out."""
import pathlib, unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLIENT = ROOT / "apps/client"


class PackageLists(unittest.TestCase):
    def test_have_every_file_of_the_app(self):
        files = [file.relative_to(CLIENT).as_posix() for file in (CLIENT / "assets").rglob("*") if file.is_file()]
        lists = sorted((ROOT / "tool/toolchain").glob("package*.txt"))
        self.assertTrue(files and lists)

        for package in lists:
            lines = package.read_text().splitlines()
            missing = [file for file in files if not any(line.endswith(f"flutter_assets/{file}") for line in lines)]
            with self.subTest(package.name):
                self.assertEqual(missing, [])


if __name__ == "__main__":
    unittest.main()
