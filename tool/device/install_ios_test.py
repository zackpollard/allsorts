#!/usr/bin/env python3
"""Checks in whose name install_ios.sh signs, and that it does nothing to any other device than the one that was named. All of Apple's
tools are pretended, and no real one can be reached from here, not even on a Mac."""
import json, os, pathlib, plistlib, shutil, subprocess, sys, tempfile, unittest, zipfile

sys.dont_write_bytecode = True  # Keeps the source folder clean.
TOOL = pathlib.Path(__file__).with_name("install_ios.sh")
ORDINARY = "bash awk sed cut wc cat find mkdir rm cp dirname unzip".split()
NAME = "io.github.zackpollard.everyfin.dev"

# Every tool of Apple's is this one, by the name that it is called by. It writes down what it was asked.
PRETENDED = '''#!/usr/bin/python3
import json, pathlib, plistlib, shutil, sys

here = pathlib.Path(__file__).parent
name, words = pathlib.Path(sys.argv[0]).name, sys.argv[1:]
with (here / "asked.jsonl").open("a") as file:
    file.write(json.dumps([name, *words]) + "\\n")

if name == "defaults":
    sys.stdout.buffer.write((here / "xcode.plist").read_bytes())
elif name == "xcrun" and words[:3] == ["devicectl", "list", "devices"]:
    shutil.copy(here / "devices.json", words[-1])
elif name == "xcrun" and "launch" in words:
    sys.exit((here / "is_shut").exists())
elif name == "xcodebuild":
    signer = pathlib.Path(words[words.index("-derivedDataPath") + 1], "Build/Products/Debug-iphoneos/Signer.app")
    signer.mkdir(parents=True, exist_ok=True)
    [identifier] = [word.split("=")[1] for word in words if word.startswith("PRODUCT_BUNDLE_IDENTIFIER=")]
    (signer / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": identifier}))
    (signer / "embedded.mobileprovision").write_text("pretended")
elif name == "codesign" and "--extract-certificates=certificate" in words:
    pathlib.Path("certificate0").write_text("pretended")
elif name == "shasum":
    print("c0ffee ", words[0])
elif name == "security":
    print("pretended")
elif name == "plutil" and words[0] == "-replace":
    path = pathlib.Path(words[-1])
    path.write_bytes(plistlib.dumps(plistlib.loads(path.read_bytes()) | {words[1]: words[3]}))
elif name == "plutil":
    print("in a week" if words[1] == "ExpirationDate" else plistlib.loads(pathlib.Path(words[-1]).read_bytes())[words[1]])
'''


def new_team(number, name, is_free):
    return {"teamID": number, "teamName": name, "isFreeProvisioningTeam": is_free, "teamType": "Personal Team" if is_free else "Company/Organization"}


OWN, COMPANY = new_team("OWN4567890", "Somebody (Personal Team)", True), new_team("COM4567890", "A company", False)


def new_device(udid, name, platform="iOS", tunnel="disconnected"):
    return {
        "hardwareProperties": {"platform": platform, "udid": udid, "marketingName": "iPad Pro", "reality": "physical"},
        "connectionProperties": {"pairingState": "paired", "tunnelState": tunnel},
        "deviceProperties": {"name": name, "osVersionNumber": "26.6", "developerModeStatus": "enabled"},
    }


class Installing(unittest.TestCase):
    def setUp(self):
        self.folder = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.tools = self.folder / "tools"
        self.tools.mkdir()
        for tool in ORDINARY:
            (self.tools / tool).symlink_to(shutil.which(tool))
        for tool in "xcrun xcodebuild codesign defaults security plutil shasum".split():
            (self.tools / tool).write_text(PRETENDED)
            (self.tools / tool).chmod(0o755)
        self.script = self.folder / "tool/device/install_ios.sh"
        self.script.parent.mkdir(parents=True)
        shutil.copy(TOOL, self.script)
        self.package = self.folder / "app.ipa"
        with zipfile.ZipFile(self.package, "w") as package:
            package.writestr("Payload/App.app/Info.plist", plistlib.dumps({"CFBundleIdentifier": NAME}))
            package.writestr("Payload/App.app/Frameworks/A.framework/A", "")
        self.know([OWN])
        self.see(new_device("ID-1", "Sofa"), new_device("ID-2", "Sofa two"), new_device("ID-3", "Kitchen"), new_device("ID-4", "Far", tunnel="unavailable"))

    def know(self, teams):
        """What Xcode has among its settings."""
        (self.tools / "xcode.plist").write_bytes(plistlib.dumps({"IDEProvisioningTeamByIdentifier": {str(index): [team] for index, team in enumerate(teams)}, "Other": [1]}))

    def see(self, *devices):
        (self.tools / "devices.json").write_text(json.dumps({"result": {"devices": devices}}))

    def put(self, device="ID-1", **names):
        environment = {"PATH": str(self.tools), "HOME": str(self.folder), "TMPDIR": str(self.folder), **names}
        done = subprocess.run([shutil.which("bash"), self.script, "put", device, self.package], env=environment, capture_output=True, text=True, timeout=60)
        return done.returncode, done.stdout + done.stderr

    def read_asked(self, tool):
        log = self.tools / "asked.jsonl"
        lines = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
        return [words for name, *words in lines if name == tool]

    def test_signs_with_the_free_team_of_a_person(self):
        for teams, given, team in (
            ([OWN], {}, "OWN4567890"),
            ([COMPANY, OWN, OWN], {}, "OWN4567890"),
            ([COMPANY, OWN], {"TEAM": "COM4567890"}, "COM4567890"),
            ([{key: value for key, value in OWN.items() if key != "isFreeProvisioningTeam"}], {}, "OWN4567890"),
        ):
            with self.subTest(teams=[team["teamID"] for team in teams], given=given):
                self.know(teams)

                code, said = self.put(**given)

                self.assertEqual(code, 0, said)
                asked = self.read_asked("xcodebuild")[-1]
                self.assertIn(f"DEVELOPMENT_TEAM={team}", asked)
                self.assertIn(f"PRODUCT_BUNDLE_IDENTIFIER={NAME}.{team}", asked)
                self.assertEqual(self.read_asked("xcrun")[-1][-1], f"{NAME}.{team}")

    def test_signs_nothing_when_it_is_not_sure_in_whose_name(self):
        for teams, reason in (
            ([], "Xcode has no Apple Account yet"),
            ([COMPANY], "None of these is the free team of a person"),
            ([OWN, new_team("TWO4567890", "Another one", True)], "There is more than one team"),
        ):
            with self.subTest(reason):
                self.know(teams)

                code, said = self.put()

                self.assertEqual((code, self.read_asked("xcodebuild"), self.read_asked("codesign")), (1, [], []))
                self.assertIn(reason, said)

    def test_finds_the_device_by_its_name_and_by_its_identifier(self):
        for wanted, found in (("ID-1", "ID-1"), ("sofa t", "ID-2"), ("KITCHEN", "ID-3")):
            with self.subTest(wanted):
                self.assertEqual(self.put(wanted)[0], 0)

                *_, install, launch = self.read_asked("xcrun")
                self.assertEqual([words[words.index("--device") + 1] for words in (install, launch)], [found, found])

    def test_touches_no_device_that_was_not_named_for_sure(self):
        for wanted, reason in (("Sofa", "Which of these?"), ("Bath", "Xcode knows no such device"), ("Far", "Far cannot be reached")):
            with self.subTest(wanted):
                code, said = self.put(wanted)

                self.assertEqual(code, 1)
                self.assertIn(reason, said)
                self.assertTrue(all(words[:3] == ["devicectl", "list", "devices"] for words in self.read_asked("xcrun")))

    def test_says_what_to_do_when_it_does_not_open(self):
        (self.tools / "is_shut").touch()

        code, said = self.put()

        self.assertEqual(code, 1)
        self.assertRegex(said, "It is there, but did not open. Unlock the device.* Only if .* not trusted: Settings")


if __name__ == "__main__":
    unittest.main()
