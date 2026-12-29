"""The project generator: whose identity goes where.

Run: python3 -m unittest discover -s scripts/tests

Every run uses a made-up source tree in a temporary folder, so no file of this checkout that git ignores
(a staged seed, a Hub.local.json) is ever read.
"""

import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
PUBLIC_ID = "io.github.ayush5harma.hub"
TEAM_PREFIXED = re.compile(r"\b[A-Z0-9]{10}\.(?:com|io|org|net|\$)")


class Tree:
    """The least source tree the generator accepts."""

    def __init__(self, root: Path):
        self.root = root
        (root / "scripts").mkdir(parents=True)
        for script in (REPO / "scripts").glob("*.py"):
            if script.name.startswith(("generate_project", "hub_identity")):
                shutil.copy(script, root / "scripts" / script.name)
        for name in ("App.swift",):
            self.write(f"Hub/{name}", "")
        self.write("HubTests/T.swift", "")
        self.write("HubUITests/U.swift", "")
        self.write("Shared/S.swift", "")
        self.write("HubWidgets/W.swift", "")
        for name in ("ExamplePlan.json", "DemoRichPlan.json", "DemoWalkthrough.mp4", "PrivacyInfo.xcprivacy",
                     "DemoResume.tex", "DemoResume.pdf", "DemoResumeFacts.json", "DemoResumeName.txt"):
            self.write(f"Hub/Resources/{name}", "{}")
        for name in ("Hub/Info.plist", "Hub/Hub.entitlements", "HubWidgets/Info.plist",
                     "HubWidgets/HubWidgets.entitlements"):
            self.write(name, "")

    def write(self, path: str, text: str) -> Path:
        url = self.root / path
        url.parent.mkdir(parents=True, exist_ok=True)
        url.write_text(text)
        return url

    def run(self, *arguments: str) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, "-I", str(self.root / "scripts/generate_project.py"), *arguments],
                              capture_output=True, text=True, cwd=self.root)

    def project(self, name: str = "Hub") -> str:
        return (self.root / f"{name}.xcodeproj/project.pbxproj").read_text()

    def exists(self, path: str) -> bool:
        return (self.root / path).exists()


def settings(project: str, key: str) -> set[str]:
    return set(re.findall(rf'\b{key} = "((?:[^"\\]|\\.)*)";', project))


PROFILE = {
    "bundleId": "org.example.myhub", "widgetBundleId": "org.example.myhub.widgets", "team": "ZZZZZ99999",
    "dataFolder": "MyFolder", "keychainServicePrefix": "org.example",
    "appKeychainGroup": "ZZZZZ99999.org.example.myhub", "sharedKeychainGroup": "ZZZZZ99999.org.example.Shared",
    "widget": True, "signing": {"identity": "x"}, "device": {"name": "x", "udid": "y"}, "features": {},
}


class GenerateProjectTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.tree = Tree(Path(self.folder.name) / "tree")
        self.profile = Path(self.folder.name) / "profile"
        self.profile.mkdir()

    def tearDown(self):
        self.folder.cleanup()

    def put(self, path: str, text: str) -> None:
        url = self.profile / path
        url.parent.mkdir(parents=True, exist_ok=True)
        url.write_text(text)

    def ok(self, *arguments: str) -> str:
        result = self.tree.run(*arguments)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def refused(self, *arguments: str) -> str:
        result = self.tree.run(*arguments)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        return result.stderr

    def assertPublic(self, project: str):
        self.assertEqual(settings(project, "DEVELOPMENT_TEAM"), set())
        self.assertIsNone(TEAM_PREFIXED.search(project))
        self.assertEqual(settings(project, "HUB_SHARED_KEYCHAIN_ACCESS_GROUP"), {""})
        self.assertEqual(settings(project, "HUB_APP_KEYCHAIN_ACCESS_GROUP"), {""})
        self.assertEqual(settings(project, "HUB_DATA_FOLDER"), {"Hub"})
        self.assertEqual(settings(project, "HUB_KEYCHAIN_SERVICE_PREFIX"), {"hub"})
        self.assertEqual(settings(project, "PRODUCT_BUNDLE_IDENTIFIER"),
                         {PUBLIC_ID, PUBLIC_ID + "Tests", PUBLIC_ID + "UITests"})
        self.assertEqual(settings(project, "CODE_SIGN_ENTITLEMENTS"), set())
        self.assertEqual(settings(project, "HUB_UPDATE_REPOSITORY"), {"ayush5harma/hub"})
        # No widget target, nothing that builds or embeds one.
        for word in ("app-extension", "Embed App Extensions", "name = HubWidgets;", "W.swift"):
            self.assertNotIn(word, project)

    def test_the_app_finds_the_frameworks_inside_itself(self):
        # A Debug build links the package as a framework in the app; with no run path to that folder the app
        # ran on a simulator and died at launch on a device (29 Dec 2026).
        self.assertEqual(self.tree.run().returncode, 0)
        self.assertIn("$(inherited) @executable_path/Frameworks",
                      settings(self.tree.project(), "LD_RUNPATH_SEARCH_PATHS"))

    def test_no_config_gives_the_public_project_only(self):
        output = self.ok()
        self.assertPublic(self.tree.project())
        self.assertFalse(self.tree.exists("Hub-local.xcodeproj"))
        self.assertIn(PUBLIC_ID, output)

    def template_build(self, **filled):
        """The template's build.json as a newcomer leaves it: only what they wrote is changed."""
        build = json.loads((REPO / "template/profile/build.json").read_text())
        build.update(filled)
        self.put("build.json", json.dumps(build))
        return build

    def test_the_template_needs_only_a_bundle_id_and_a_team(self):
        self.template_build(bundleId="org.example.hub", team="ZZZZZ99999")
        self.ok("--profile", str(self.profile))
        local = self.tree.project("Hub-local")
        self.assertEqual(settings(local, "DEVELOPMENT_TEAM"), {"ZZZZZ99999"})
        self.assertEqual(settings(local, "HUB_APP_KEYCHAIN_ACCESS_GROUP"), {"ZZZZZ99999.org.example.hub"})
        self.assertEqual(settings(local, "HUB_SHARED_KEYCHAIN_ACCESS_GROUP"), {"ZZZZZ99999.org.example.hub.shared"})
        self.assertIn("name = HubWidgets;", local)
        self.assertIn("Embed App Extensions", local)
        self.assertIn("org.example.hub.HubWidgets", settings(local, "PRODUCT_BUNDLE_IDENTIFIER"))
        self.assertEqual(settings(local, "CODE_SIGN_ENTITLEMENTS"),
                         {"Hub/Hub.entitlements", "HubWidgets/HubWidgets.entitlements"})
        scheme = (self.tree.root / "Hub-local.xcodeproj/xcshareddata/xcschemes/Hub.xcscheme").read_text()
        self.assertIn("container:Hub-local.xcodeproj", scheme)
        self.assertNotIn("container:Hub.xcodeproj", scheme)

    def test_a_profile_never_reaches_the_tracked_project(self):
        self.ok()
        public = self.tree.project()
        self.put("build.json", json.dumps(PROFILE))
        self.put("plan/PersonalPlan.json", "{}")
        self.ok("--profile", str(self.profile))
        self.assertEqual(self.tree.project(), public)
        local = self.tree.project("Hub-local")
        self.assertEqual(settings(local, "HUB_DATA_FOLDER"), {"MyFolder"})
        self.assertEqual(settings(local, "HUB_KEYCHAIN_SERVICE_PREFIX"), {"org.example"})
        self.assertEqual(settings(local, "HUB_SHARED_KEYCHAIN_ACCESS_GROUP"), {"ZZZZZ99999.org.example.Shared"})
        self.assertEqual(settings(local, "PRODUCT_BUNDLE_IDENTIFIER"),
                         {"org.example.myhub", "org.example.myhub.widgets", "org.example.myhubTests",
                          "org.example.myhubUITests"})

    def test_a_build_of_your_own_follows_no_repository_until_it_names_one(self):
        for build in ({}, {"bundleId": "org.example.other"}, dict(PROFILE, updateRepository="")):
            self.put("build.json", json.dumps(build))
            self.ok("--profile", str(self.profile))
            self.assertEqual(settings(self.tree.project("Hub-local"), "HUB_UPDATE_REPOSITORY"), {""}, build)
        # A profile with no build.json is still a build of your own.
        (self.profile / "build.json").unlink()
        self.ok("--profile", str(self.profile))
        self.assertEqual(settings(self.tree.project("Hub-local"), "HUB_UPDATE_REPOSITORY"), {""})
        self.put("build.json", json.dumps({"updateRepository": "someone/their-fork"}))
        output = self.ok("--profile", str(self.profile))
        self.assertEqual(settings(self.tree.project("Hub-local"), "HUB_UPDATE_REPOSITORY"), {"someone/their-fork"})
        self.assertIn("update check: someone/their-fork", output)
        self.assertPublic(self.tree.project())

    def test_a_repository_the_app_could_not_use_is_refused(self):
        for value in ("someone", "someone/fork/extra", "https://github.com/someone/fork", "../fork", "someone/.", 7):
            self.put("build.json", json.dumps({"updateRepository": value}))
            self.assertIn("updateRepository", self.refused("--profile", str(self.profile)), value)

    def test_hub_local_json_is_the_identity_without_a_profile_argument(self):
        self.tree.write("Hub.local.json", json.dumps(PROFILE))
        self.ok()
        self.assertPublic(self.tree.project())
        self.assertEqual(settings(self.tree.project("Hub-local"), "DEVELOPMENT_TEAM"), {"ZZZZZ99999"})

    def test_a_profile_wins_over_hub_local_json(self):
        self.tree.write("Hub.local.json", json.dumps(dict(PROFILE, team="LOCAL00000", appKeychainGroup=None,
                                                          sharedKeychainGroup=None)))
        self.put("build.json", json.dumps(PROFILE))
        self.ok("--profile", str(self.profile))
        self.assertEqual(settings(self.tree.project("Hub-local"), "DEVELOPMENT_TEAM"), {"ZZZZZ99999"})

    def test_a_team_without_group_names_derives_them(self):
        self.put("build.json", json.dumps({"bundleId": "org.example.other", "team": "ZZZZZ99999"}))
        self.ok("--profile", str(self.profile))
        local = self.tree.project("Hub-local")
        self.assertEqual(settings(local, "HUB_APP_KEYCHAIN_ACCESS_GROUP"), {"ZZZZZ99999.org.example.other"})
        self.assertEqual(settings(local, "HUB_SHARED_KEYCHAIN_ACCESS_GROUP"), {"ZZZZZ99999.org.example.other.shared"})
        self.assertIn("org.example.other.HubWidgets", settings(local, "PRODUCT_BUNDLE_IDENTIFIER"))

    def test_widget_false_leaves_the_widget_out(self):
        self.put("build.json", json.dumps(dict(PROFILE, widget=False)))
        self.ok("--profile", str(self.profile))
        self.assertNotIn("app-extension", self.tree.project("Hub-local"))

    def test_profile_files_are_bundled_under_the_names_the_app_reads(self):
        self.put("build.json", json.dumps(PROFILE))
        for path in ("plan/PersonalPlan.json", "cards/CardsPersonal.json", "documents/Example deed.pdf",
                     "media/Tour.mp4", "media/PropertyPlan.jpg", "resume/resume.tex", "resume/resume.pdf",
                     "resume/facts.json", "resume/name.txt"):
            self.put(path, "{}" if path.endswith(".json") else path)
        self.put("documents/notes.txt", "not a paper")
        self.put("media/.DS_Store", "junk")
        self.ok("--profile", str(self.profile))
        expected = {"PersonalPlan.json", "CardsPersonal.json", "Example deed.pdf", "Tour.mp4", "PropertyPlan.jpg",
                    "PersonalResume.tex", "PersonalResume.pdf", "PersonalResumeFacts.json", "PersonalResumeName.txt"}
        staged = self.tree.root / ".hub-local/resources"
        self.assertEqual({p.name for p in staged.iterdir()}, expected)
        self.assertEqual((staged / "PersonalResume.tex").read_text(), "resume/resume.tex")
        local = self.tree.project("Hub-local")
        for name in expected:
            self.assertIn(f"/* file:.hub-local/resources/{name} */", local)
            self.assertNotIn(name, self.tree.project())
        self.assertNotIn("notes.txt", local)

        # A file taken out of the profile does not linger in the next build.
        (self.profile / "media/Tour.mp4").unlink()
        self.ok("--profile", str(self.profile))
        self.assertNotIn("Tour.mp4", {p.name for p in staged.iterdir()})

    def test_personal_bundles_the_staged_seed_files_for_hub_local_json(self):
        self.tree.write("Hub.local.json", json.dumps(PROFILE))
        self.tree.write("Hub/Resources/PersonalPlan.json", "{}")
        self.tree.write("PersonalDocuments/Example.pdf", "x")
        self.ok("--personal")
        local = self.tree.project("Hub-local")
        self.assertIn("PersonalPlan.json", local)
        self.assertIn("Example.pdf", local)
        self.assertNotIn("PersonalPlan.json", self.tree.project())
        self.assertNotIn("Example.pdf", self.tree.project())

    def test_personal_without_an_identity_is_refused(self):
        """Public names would install a second, empty app beside the owner's."""
        self.tree.write("Hub/Resources/PersonalPlan.json", "{}")
        self.assertIn("build.json", self.refused("--personal"))
        self.assertFalse(self.tree.exists("Hub-local.xcodeproj"))

    def test_mistakes_are_refused_rather_than_built_with_other_names(self):
        for changed, word in (
            ({"bundleID": "org.example.typo"}, "bundleID"),
            ({"team": "short"}, "team"),
            ({"team": "", "appKeychainGroup": None, "sharedKeychainGroup": None, "widget": True}, "widget"),
            ({"team": "", "widget": False}, "team"),
            ({"dataFolder": "../elsewhere"}, "dataFolder"),
            ({"keychainServicePrefix": "has space"}, "keychainServicePrefix"),
        ):
            with self.subTest(changed):
                self.put("build.json", json.dumps(dict(PROFILE, **changed)))
                self.assertIn(word, self.refused("--profile", str(self.profile)))
        self.assertIn("nowhere", self.refused("--profile", str(self.profile / "nowhere")))

    def test_placeholders_and_ids_outside_the_app_are_refused_with_what_to_write(self):
        for changed, word in (
            ({"team": "ABCDE12345"}, "your own 10-character"),
            ({"bundleId": "com.example.hub"}, "com.yourname.hub"),
            ({"appKeychainGroup": "ZZZZZ99999.com.example.hub"}, "appKeychainGroup still holds"),
            ({"sharedKeychainGroup": "LOCAL00000.org.example.Shared"}, "must start with your team, ZZZZZ99999."),
            ({"widgetBundleId": "org.example.elsewhere.widgets"}, "org.example.myhub.HubWidgets"),
        ):
            with self.subTest(changed):
                self.put("build.json", json.dumps(dict(PROFILE, **changed)))
                self.assertIn(word, self.refused("--profile", str(self.profile)))

    def test_a_profile_with_a_team_and_no_bundle_id_does_not_borrow_the_published_one(self):
        self.put("build.json", json.dumps({"team": "ZZZZZ99999"}))
        self.assertIn("write bundleId", self.refused("--profile", str(self.profile)))
        # Without a team nothing is signed, so the public names are still fine.
        self.put("build.json", json.dumps({"team": ""}))
        self.ok("--profile", str(self.profile))
        self.assertIn(PUBLIC_ID, settings(self.tree.project("Hub-local"), "PRODUCT_BUNDLE_IDENTIFIER"))

    def test_a_broken_seed_or_a_clashing_name_is_refused(self):
        self.put("build.json", json.dumps(PROFILE))
        self.put("plan/PersonalPlan.json", "{ not json")
        self.assertIn("PersonalPlan.json", self.refused("--profile", str(self.profile)))
        self.put("plan/PersonalPlan.json", "{}")
        self.put("media/ExamplePlan.json", "{}")
        self.assertIn("ExamplePlan.json", self.refused("--profile", str(self.profile)))

    def test_a_file_still_in_icloud_is_refused(self):
        self.put("build.json", json.dumps(PROFILE))
        self.put("documents/.Example.pdf.icloud", "placeholder")
        self.assertIn("iCloud", self.refused("--profile", str(self.profile)))
        # Nor may a settings file that is still there fall through to the public names.
        (self.profile / "documents/.Example.pdf.icloud").unlink()
        (self.profile / "build.json").unlink()
        self.put(".build.json.icloud", "placeholder")
        self.assertIn("iCloud", self.refused("--profile", str(self.profile)))


class SourceTests(unittest.TestCase):
    """What this checkout itself carries."""

    def test_the_tracked_project_is_the_public_one(self):
        project = (REPO / "Hub.xcodeproj/project.pbxproj").read_text()
        self.assertEqual(settings(project, "DEVELOPMENT_TEAM"), set())
        self.assertIsNone(TEAM_PREFIXED.search(project))
        self.assertNotIn("app-extension", project)
        self.assertIn(f'PRODUCT_BUNDLE_IDENTIFIER = "{PUBLIC_ID}";', project)

    def test_no_source_names_a_team(self):
        found = []
        for folder in ("Hub", "Shared", "HubWidgets", "Core/Sources", "scripts"):
            for path in (REPO / folder).rglob("*"):
                if path.suffix not in (".swift", ".py", ".plist", ".entitlements", ".sh") or "tests" in path.parts:
                    continue
                if TEAM_PREFIXED.search(path.read_text(errors="replace")):
                    found.append(str(path.relative_to(REPO)))
        self.assertEqual(found, [])

    def test_both_info_plists_carry_the_build_names(self):
        for path, keys in (("Hub/Info.plist", ("HubDataFolder", "HubKeychainServicePrefix",
                                                      "HubSharedKeychainAccessGroup", "HubAppKeychainAccessGroup")),
                           ("HubWidgets/Info.plist", ("HubKeychainServicePrefix", "HubSharedKeychainAccessGroup"))):
            plist = plistlib.loads((REPO / path).read_bytes())
            for key in keys:
                self.assertRegex(plist.get(key, ""), r"^\$\(HUB_[A-Z_]+\)$", f"{path} {key}")
        app = plistlib.loads((REPO / "Hub/Info.plist").read_bytes())
        self.assertEqual(app["CFBundleURLTypes"][0]["CFBundleURLName"], "$(PRODUCT_BUNDLE_IDENTIFIER)")


if __name__ == "__main__":
    unittest.main()
