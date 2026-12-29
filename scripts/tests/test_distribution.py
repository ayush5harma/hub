"""The unsigned IPA and the source file that lists it.

Run: python3 -m unittest discover -s scripts/tests

build-ipa.sh is given a made-up .app with --app, so nothing is compiled here.
"""
from __future__ import annotations

import hashlib
import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
PUBLIC_ID = "io.github.ayush5harma.hub"
INFO = {
    "CFBundleIdentifier": PUBLIC_ID, "CFBundleShortVersionString": "3.2", "CFBundleVersion": "45",
    "MinimumOSVersion": "27.0", "CFBundleExecutable": "Hub", "HubDataFolder": "Hub",
    "HubKeychainServicePrefix": "hub", "HubSharedKeychainAccessGroup": "", "HubAppKeychainAccessGroup": "",
    "HubUpdateRepository": "ayush5harma/hub",
}


def make_app(folder: Path, info: dict | None = None, extra: dict[str, bytes] | None = None) -> Path:
    app = folder / "Hub.app"
    app.mkdir(parents=True)
    (app / "Info.plist").write_bytes(plistlib.dumps(info or INFO, fmt=plistlib.FMT_BINARY))
    for name, data in dict({"Hub": b"binary", "ExamplePlan.json": b"{}", "DemoRichPlan.json": b"{}",
                            "DemoWalkthrough.mp4": b"clip", "DemoResume.pdf": b"%PDF"}, **(extra or {})).items():
        url = app / name
        url.parent.mkdir(parents=True, exist_ok=True)
        url.write_bytes(data)
    return app


class BuildIPATests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name)
        self.out = self.root / "out"

    def tearDown(self):
        self.folder.cleanup()

    def pack(self, app: Path, *arguments: str) -> subprocess.CompletedProcess:
        return subprocess.run([str(REPO / "scripts/build-ipa.sh"), "--app", str(app), "--out", str(self.out), *arguments],
                              capture_output=True, text=True)

    def test_a_clean_app_is_packed_and_its_size_and_checksum_printed(self):
        result = self.pack(make_app(self.root / "clean"))
        self.assertEqual(result.returncode, 0, result.stderr)
        ipa = self.out / "Hub-3.2.ipa"
        self.assertIn(str(ipa.stat().st_size), result.stdout)
        self.assertIn(hashlib.sha256(ipa.read_bytes()).hexdigest(), result.stdout)
        with zipfile.ZipFile(ipa) as archive:
            self.assertIn("Payload/Hub.app/Info.plist", archive.namelist())

    def test_the_packed_executable_does_not_name_the_builders_folders(self):
        """A build that is not an archive keeps a debug map of full paths, account name included."""
        source = self.root / "main.c"
        source.write_text("int main(void) { return 0; }\n")
        binary = self.root / "binary"
        subprocess.run(["xcrun", "clang", "-g", "-c", str(source), "-o", str(self.root / "unit.o")], check=True)
        subprocess.run(["xcrun", "clang", str(self.root / "unit.o"), "-o", str(binary)], check=True)
        self.assertIn(b"unit.o", binary.read_bytes())
        result = self.pack(make_app(self.root / "macho", extra={"Hub": binary.read_bytes()}))
        self.assertEqual(result.returncode, 0, result.stderr)
        with zipfile.ZipFile(self.out / "Hub-3.2.ipa") as archive:
            self.assertNotIn(b"unit.o", archive.read("Payload/Hub.app/Hub"))

    def assertRefused(self, label: str, word: str, **app):
        with self.subTest(label):
            result = self.pack(make_app(self.root / label, **app))
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn(word, result.stderr)
            self.assertEqual(list(self.out.glob("*.ipa")), [], "nothing is left to publish")

    def test_anything_private_stops_the_packing(self):
        for label, name in (("seed", "PersonalPlan.json"), ("cards", "CardsPersonal.json"), ("pdf", "Deed.pdf"),
                            ("upper", "DEED.PDF"), ("nested", "Docs/Deed.pdf"), ("profile", "embedded.mobileprovision"),
                            ("settings", "build.json"), ("folder", "profile.json"), ("resume", "PersonalResume.tex"),
                            ("name", "PersonalResumeName.txt"), ("image", "PropertyPlan.jpg"),
                            ("video", "Tour.mov"), ("backup", "Hub backup.hubbackup"), ("key", "Signing.p12"),
                            ("widget", "PlugIns/HubWidgets.appex/Info.plist")):
            self.assertRefused(label, Path(name).name if "appex" not in name else "appex", extra={name: b"x"})

    def test_names_that_are_not_the_public_ones_stop_the_packing(self):
        group = "ZZZZZ99999.org.example.myhub"
        self.assertRefused("appgroup", "team", info=dict(INFO, HubAppKeychainAccessGroup=group))
        self.assertRefused("shared", "team", info=dict(INFO, HubSharedKeychainAccessGroup=group))
        self.assertRefused("anywhere", "team", info=dict(INFO, Something={"deep": [group]}))
        self.assertRefused("bundle", "org.example", info=dict(INFO, CFBundleIdentifier="org.example.myhub"))
        self.assertRefused("data", "HubDataFolder", info=dict(INFO, HubDataFolder="MyFolder"))
        self.assertRefused("prefix", "HubKeychainServicePrefix", info=dict(INFO, HubKeychainServicePrefix="org.example"))

    def test_a_version_that_does_not_match_is_refused(self):
        result = self.pack(make_app(self.root / "v"), "9.9")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("9.9", result.stderr)


class OwnSourceTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name)
        self.source = self.root / "apps.json"
        # The published source without its releases: these tests record their own, and must not
        # depend on how many the repository has published (two from 3.3 on, which broke one).
        published = json.loads((REPO / "site/apps.json").read_text())
        for app in published["apps"]:
            app["versions"] = []
        self.source.write_text(json.dumps(published))

    def tearDown(self):
        self.folder.cleanup()

    def ipa(self, name: str = "Hub.ipa", **changed) -> Path:
        path = self.root / name
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("Payload/Hub.app/Info.plist", plistlib.dumps(dict(INFO, **changed)))
        return path

    def record(self, ipa: Path, version: str = "3.2", notes: str = "First") -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, "-I", str(REPO / "scripts/own-source.py"), "--version", version,
                               "--ipa", str(ipa), "--notes", notes, "--date", "2026-12-27", "--source", str(self.source)],
                              capture_output=True, text=True)

    def test_a_release_is_listed_with_what_eider_checks(self):
        ipa = self.ipa()
        for notes in ("First", "Again"):
            result = self.record(ipa, notes=notes)
            self.assertEqual(result.returncode, 0, result.stderr)
        source = json.loads(self.source.read_text())
        [app] = source["apps"]
        self.assertEqual(app["bundleIdentifier"], PUBLIC_ID)
        [version] = app["versions"]
        self.assertEqual(version, {
            "version": "3.2", "buildVersion": "45", "date": "2026-12-27", "localizedDescription": "Again",
            "downloadURL": "https://github.com/ayush5harma/hub/releases/download/v3.2/Hub-3.2.ipa",
            "size": ipa.stat().st_size, "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(), "minOSVersion": "27.0",
        })

        newer = self.ipa(CFBundleShortVersionString="3.3")
        self.assertEqual(self.record(newer, "3.3").returncode, 0)
        [app] = json.loads(self.source.read_text())["apps"]
        self.assertEqual([v["version"] for v in app["versions"]], ["3.3", "3.2"], "newest first")

    def test_an_ipa_that_is_not_the_release_is_refused(self):
        before = self.source.read_text()
        other = self.ipa("other.ipa", CFBundleIdentifier="org.example.other")
        for ipa, version in ((other, "3.2"), (self.ipa(), "3.3")):
            self.assertNotEqual(self.record(ipa, version).returncode, 0)
        self.assertEqual(self.source.read_text(), before)

    def test_the_committed_source_is_an_altstore_source(self):
        source = json.loads((REPO / "site/apps.json").read_text())
        self.assertTrue(source["name"] and source["identifier"])
        [app] = source["apps"]
        self.assertEqual(app["bundleIdentifier"], PUBLIC_ID)
        self.assertEqual(app["developerName"], "ayush5harma")
        self.assertTrue(app["iconURL"].startswith("https://"))
        for version in app["versions"]:
            self.assertRegex(version["sha256"], r"^[0-9a-f]{64}$")


if __name__ == "__main__":
    unittest.main()
