#!/usr/bin/env python3
"""The make-my-hub skill quotes scripts, flags, files, keys, headings and screen labels. Run:
python3 -m unittest discover -s scripts/tests

A skill is read by an agent that acts on it, so a name that stopped existing is not a typo: it is a command
that fails, or a screen the person cannot find. Each test ties one kind of quotation to the tree. In the
skill's files bold is kept for labels the app draws, so that it can be checked.
"""
from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SKILL = ROOT / ".claude/skills/make-my-hub"
TEMPLATE = ROOT / "template/profile"
DOCUMENTS = [SKILL / "SKILL.md", *sorted((SKILL / "reference").glob("*.md"))]

sys.path.insert(0, str(ROOT / "scripts"))
import hub_identity  # noqa: E402
import hub_profile  # noqa: E402
import plan_schema  # noqa: E402

FENCE = re.compile(r"^```(\w*)\n(.*?)^```", re.M | re.S)
SPAN = re.compile(r"`([^`\n]+)`")
URL = re.compile(r"(?:https?|eider)://\S+")
FILE = re.compile(r"\.(json|md|py|sh|tex|pdf|plist|txt|jpg|swift|xcodeproj)$")
COMMAND = ("python3 ", "scripts/", "bash ", "git ", "grep ", "find ", "open ", "swift ", "xcrun ", "rm ", "cp ")
# Written by a script or by the app, so absent from a clone.
MADE_LATER = {"Hub-local.xcodeproj"}
PROFILE_FOLDERS = ("plan", "cards", "documents", "media", "photos", "resume", "hub", "signing")
# Words the skill writes in backticks that are no key of the plan and none of build.json's: why each may stand.
OTHER_WORDS = {
    "init": "a subcommand of hub_profile.py",
    "check": "a subcommand of hub_profile.py",
    "leftovers": "a subcommand of hub_profile.py",
    "cp": "the shell command",
    "ok": "the last line check prints",
    "false": "a JSON value",
}
# Keys of the profile's other files, which no table in scripts/ holds; each must be in the two guides.
FILE_KEYS = {
    "hiddenAreas": "settings.json",
    "updated": "profile.json",
    "productKey": "cards/CardsPersonal.json",
    "address": "hub/connection.json",
    "sheetAddress": "hub/connection.json",
}
# Text the skill writes into a field, in backticks, that is no choice of the plan format.
WRITTEN_TEXTS = {"TDS not known": "the note on a payment whose tax withheld was not said"}
IDENTITY_PARTS = {"signing": ("identity", *hub_profile.SIGNING_FILES), "device": ("name", "udid")}
# A heading the skill sends the reader to, and the document that has it.
HEADINGS = (
    ("README.md", "Install"),
    ("README.md", "Updates"),
    ("template/profile/README.md", "Signing, for `release_personal.sh`"),
    ("docs/YOUR-OWN-HUB.md", "Moving from a build of your own to the public app"),
    ("docs/YOUR-OWN-HUB.md", "Move to a new phone"),
)
# Every label in the order each file walks through them, with the source of the screen it is on. A label that
# exists somewhere in the app is not enough: the person looks for it where the skill says.
WELCOME, IMPORT = "Hub/Views/HubWelcomeView.swift", "Hub/Views/HubProfileImportView.swift"
SETTINGS, BACKUP = "Hub/Views/Navigation/HubSettingsView.swift", "Hub/Views/BackupView.swift"
EXPORT, EVIDENCE = "Hub/Views/HubProfileExportView.swift", "Hub/Views/EvidenceView.swift"
LABELS = {
    "SKILL.md": [
        ("Settings", SETTINGS), ("Restore a backup or a profile", WELCOME), ("Import a profile", WELCOME),
        ("Choose folder", IMPORT), ("Export profile folder", EXPORT), ("Areas", SETTINGS), ("Settings", SETTINGS),
        ("Your name", SETTINGS), ("Settings", SETTINGS),
    ],
    "phone-and-build.md": [
        ("Restore a backup or a profile", WELCOME), ("Import a profile", WELCOME), ("Choose folder", IMPORT),
        ("Today", "Hub/Views/Navigation/HubTodayView.swift"), ("Backup & restore", SETTINGS),
        ("Import a profile folder", BACKUP), ("Choose folder", IMPORT), ("In this folder", IMPORT),
        ("What changes", IMPORT), ("Stays as it is", IMPORT), ("Not imported", IMPORT), ("Import", IMPORT),
        ("Continue", IMPORT), ("What changes", IMPORT), ("Apply a plan update", IMPORT),
        ("Start with my plan", WELCOME),
    ],
    "plan-walkthrough.md": [("Start fresh", WELCOME), ("Prepare meeting report", EVIDENCE), ("Evidence", EVIDENCE)],
    "update-groups.md": [
        ("Backup & restore", SETTINGS), ("Export profile folder", BACKUP), ("Export profile folder", EXPORT),
        ("Backup & restore", SETTINGS), ("Import a profile folder", BACKUP), ("Apply a plan update", IMPORT),
        ("Apply this update", IMPORT),
    ],
}


def commands(text: str) -> list[str]:
    """Every command the text gives: lines of the shell blocks, and inline spans that start like one."""
    lines: list[str] = []
    for language, body in FENCE.findall(text):
        if language == "sh":
            lines += body.replace("\\\n", " ").splitlines()
    return lines + [span for span in SPAN.findall(FENCE.sub("", text)) if span.startswith(COMMAND)]


def words(command: str) -> list[str]:
    return command.split("#")[0].split()


def quoted(text: str) -> list[str]:
    """Inline spans that are one thing (a path may hold spaces), and the words of the commands."""
    spans = [s for s in SPAN.findall(FENCE.sub("", text)) if not s.startswith(COMMAND)]
    return spans + [w for c in commands(text) for w in words(c)]


def guides() -> str:
    return (TEMPLATE / "README.md").read_text() + (ROOT / "docs/PROFILE-FILES.md").read_text()


class SkillTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.texts = {path: path.read_text(encoding="utf-8") for path in DOCUMENTS}

    def test_has_its_name_and_stays_short(self) -> None:
        text = self.texts[SKILL / "SKILL.md"]
        head = re.match(r"---\n(.*?)\n---\n", text, re.S)
        self.assertIsNotNone(head)
        self.assertIn("name: make-my-hub\n", head.group(1) + "\n")
        self.assertRegex(head.group(1), r"(?m)^description: \S.{40,}")
        self.assertLessEqual(len(text.splitlines()), 150)
        for reference in (SKILL / "reference").glob("*.md"):
            self.assertIn(f"reference/{reference.name}", text, "a reference file nothing points to")

    def test_every_file_it_names_exists(self) -> None:
        readmes = guides()
        template_names = {p.name for p in TEMPLATE.rglob("*")}
        for path, text in self.texts.items():
            prose = URL.sub("", text)
            tree = re.findall(r"(?<![\w/.-])(?:scripts|docs|template|Core|Hub|Shared|Design|site|tools)/[\w./-]*[\w/]", prose)
            for name in tree:
                self.assertTrue((ROOT / name).exists(), f"{path.name}: {name} is not in the tree")
            for item in quoted(prose):
                item = item.strip("'\"")
                if item.startswith("--") or not FILE.search(item) or any(c in item for c in "<>*") or item in MADE_LATER:
                    continue
                # A path is taken whole: plan/connection.json is not excused by there being a connection.json.
                known = (any((base / item).exists() for base in (ROOT, SKILL, TEMPLATE)) or item in readmes
                         or ("/" not in item and (item in template_names or item in readmes)))
                self.assertTrue(known, f"{path.name}: {item} is no file of the tree or of a profile")

    def test_every_script_flag_and_subcommand_exists(self) -> None:
        sources = {p.name: p.read_text(encoding="utf-8") for p in (ROOT / "scripts").iterdir() if p.is_file()}
        seen = set()
        for path, text in self.texts.items():
            for command in commands(text):
                parts = words(command)
                for index, part in enumerate(parts):
                    if not (part.startswith("scripts/") and part.endswith((".py", ".sh"))):
                        continue
                    name = part.split("/")[-1]
                    self.assertIn(name, sources, f"{path.name}: {part}")
                    seen.add(name)
                    rest = parts[index + 1:]
                    for flag in (w for w in rest if w.startswith("--")):
                        self.assertRegex(sources[name], re.escape(flag) + r"(?![\w-])",
                                         f"{path.name}: {name} has no {flag}")
                    if name == "hub_profile.py" and rest:
                        self.assertIn(f"hub_profile.py {rest[0]} ", sources[name], f"{path.name}: {command}")
            for span in SPAN.findall(FENCE.sub("", text)):
                if span.startswith("--"):
                    self.assertTrue(any(span.split()[0] in s for s in sources.values()), f"{path.name}: {span}")
        self.assertLessEqual({"hub_profile.py", "generate_project.py", "release_personal.sh",
                              "public-tree-check.sh"}, seen)

    def test_every_label_is_on_the_screen_it_is_named_on(self) -> None:
        for path, text in self.texts.items():
            labels = [" ".join(found.split()) for found in re.findall(r"\*\*(.+?)\*\*", FENCE.sub("", text), re.S)]
            expected = LABELS[path.name]
            self.assertEqual(labels, [label for label, _ in expected],
                             f"{path.name}: its labels changed; say in LABELS which screen draws each")
            for label, screen in expected:
                self.assertIn(f'"{label}"', (ROOT / screen).read_text(encoding="utf-8"), f"{screen}: {label}")

    def test_every_heading_it_sends_the_reader_to_exists(self) -> None:
        said = " ".join(" ".join(self.texts.values()).split())
        for document, heading in HEADINGS:
            self.assertIn(f'"{heading}"', said, "a heading in the table that the skill no longer names")
            text = (ROOT / document).read_text(encoding="utf-8")
            self.assertRegex(text, rf"(?m)^#+ (\d+\. )?{re.escape(heading)}$", f"{document} has no {heading!r}")

    def test_every_key_it_names_exists(self) -> None:
        plan = {f.name for kind in plan_schema.TYPES for f in plan_schema.fields(kind)}
        roots = {f.name for f in plan_schema.fields("PlanData")}
        known = (plan | set(hub_identity.FIELDS) | set(hub_profile.AREAS) | set(hub_profile.OPERATIONS)
                 | set(OTHER_WORDS) | set(FILE_KEYS))
        for key, file in FILE_KEYS.items():
            self.assertRegex(guides(), rf"\b{key}\b", f"{file}: neither guide names {key}")
        checked = 0
        for path, text in self.texts.items():
            for span in SPAN.findall(FENCE.sub("", text)):
                written = re.fullmatch(r'"(\w+)": .+', span)
                word = written.group(1) if written else span.replace("[]", "")
                if re.fullmatch(r"[A-Z][a-z]+(?:[A-Z][a-z]+)+", word):
                    self.assertIn(word, plan_schema.TYPES, f"{path.name}: {span}")
                elif re.fullmatch(r"[a-z]\w*", word):
                    self.assertIn(word, known, f"{path.name}: {span}")
                elif re.fullmatch(r"[A-Za-z]\w*(\.\w+)+", word) and not FILE.search(word):
                    root, *rest = word.split(".")
                    if root in IDENTITY_PARTS:
                        self.assertIn(".".join(rest), IDENTITY_PARTS[root], f"{path.name}: {span}")
                    else:
                        self.assertIn(root, roots, f"{path.name}: {span}")
                        kind = "PlanData"
                        for part in (root, *rest):
                            found = {f.name: f for f in plan_schema.fields(kind)} if kind else {}
                            self.assertIn(part, found, f"{path.name}: {span}")
                            kind = found[part].of if found[part].of in plan_schema.TYPES else ""
                else:
                    continue
                checked += 1
        self.assertGreater(checked, 80)

    def test_every_choice_word_it_gives_is_one_the_app_takes(self) -> None:
        words: dict[str, set[str]] = {}
        for kind in plan_schema.TYPES:
            for field in plan_schema.fields(kind):
                words.setdefault(field.name, set()).update((*field.words, *field.also))
        every = set().union(*words.values())
        for path, text in self.texts.items():
            for span in SPAN.findall(FENCE.sub("", text)):
                # A word in quotes, or one that starts with a capital and is no type, file or path.
                quoted_word = re.fullmatch(r'"([A-Za-z]+(?: [A-Za-z]+)*)"', span)
                capital = re.fullmatch(r"[A-Z][A-Za-z]*(?: [A-Za-z]+)*", span)
                if quoted_word or (capital and span not in plan_schema.TYPES and span not in WRITTEN_TEXTS):
                    word = quoted_word.group(1) if quoted_word else span
                    self.assertIn(word, every, f"{path.name}: no choice of the plan format is {span}")
        # And where it lists the words of one field, they are that field's.
        walkthrough = " ".join(self.texts[SKILL / "reference/plan-walkthrough.md"].split())
        for name, pattern in (("status", r"`status` is how sure a figure is: (.*?)\. "),
                              ("regime", r"write `regime` as (.*?); ")):
            found = re.search(pattern, walkthrough)
            self.assertIsNotNone(found, name)
            given = [word.strip('"') for word in SPAN.findall(found.group(1))]
            self.assertGreater(len(given), 1, name)
            fields = [f for kind in plan_schema.TYPES for f in plan_schema.fields(kind) if f.name == name]
            self.assertTrue(any(set(given) <= {*f.words, *f.also} for f in fields), f"{name}: {given}")

    def test_the_settings_example_holds_what_the_import_reads(self) -> None:
        source = (ROOT / "Core/Sources/HubCore/ProfileFolder.swift").read_text(encoding="utf-8")
        struct = re.search(r"struct ProfileSettings\b.*?\n    public init", source, re.S).group(0)
        read = set(re.findall(r"public var (\w+): ", struct)) - {"isEmpty"}
        text = self.texts[SKILL / "reference/plan-walkthrough.md"]
        example = re.search(r"<!-- test: settings -->\n```json\n(.*?)^```", text, re.M | re.S)
        self.assertIsNotNone(example)
        self.assertEqual(set(json.loads(example.group(1))), read)

    def test_every_profile_path_it_names_exists(self) -> None:
        readmes = guides()
        checked = 0
        for path, text in self.texts.items():
            for item in quoted(URL.sub("", text)):
                item = item.strip("'\"").removeprefix("<folder>/")
                if item.split("/")[0] not in PROFILE_FOLDERS or "/" not in item or any(c in item for c in "<>*"):
                    continue
                self.assertTrue((TEMPLATE / item).exists() or item in readmes,
                                f"{path.name}: {item} is no path of a profile")
                checked += 1
        self.assertGreater(checked, 20)

    def test_it_says_what_to_do_with_every_file_of_the_template(self) -> None:
        text = self.texts[SKILL / "SKILL.md"]
        for file in TEMPLATE.rglob("*"):
            if file.is_file() and file.name != ".DS_Store":
                name = file.relative_to(TEMPLATE).as_posix()
                self.assertIn(f"`{name}`", text, "init writes it, and the skill says nothing about it")

    def test_areas_are_the_apps(self) -> None:
        line = re.search(r"^Areas: (.*?)\. At\s", self.texts[SKILL / "reference/plan-walkthrough.md"], re.M | re.S)
        self.assertEqual(tuple(SPAN.findall(line.group(1))), hub_profile.AREAS)


class SkillExampleTests(unittest.TestCase):
    """The JSON a reader is told to start from is checked as their own folder would be."""

    def block(self, marker: str, file: str = "plan-walkthrough.md") -> dict:
        text = (SKILL / "reference" / file).read_text(encoding="utf-8")
        found = re.search(rf"<!-- test: {re.escape(marker)} -->\n```json\n(.*?)^```", text, re.M | re.S)
        self.assertIsNotNone(found, marker)
        return json.loads(found.group(1))

    def test_the_blank_blocks_and_the_update_pass_the_check(self) -> None:
        tmp = Path(tempfile.mkdtemp(prefix="hub-skill-test-"))
        self.addCleanup(shutil.rmtree, tmp, True)
        plan = self.block("plan")
        for section in ("homeStatus", "financeWorkspace", "healthWorkspace"):
            plan[section] = self.block(f"section {section}")
        # The rows the example update tests before it changes them.
        plan["tasks"] = [{"id": "call-lender", "stage": "Loan sanction", "title": "Call", "detail": "",
                          "required": True, "complete": False, "dueDate": "2027-02-03", "notes": ""}]
        update = self.block("update", "update-groups.md")
        for name, content in (("plan/PersonalPlan.json", plan), ("cards/CardsPersonal.json", self.block("cards")),
                              (f"plan/updates/{update['id']}.json", update)):
            (tmp / name).parent.mkdir(parents=True, exist_ok=True)
            (tmp / name).write_text(json.dumps(content), encoding="utf-8")
        result = subprocess.run([sys.executable, "-I", str(ROOT / "scripts/hub_profile.py"), "check", str(tmp)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn(f"plan/updates/{update['id']}.json applies to plan/PersonalPlan.json", result.stdout)


@unittest.skipUnless((ROOT / ".git").exists(), "not a git checkout")
class IgnoreRuleTests(unittest.TestCase):
    def ignored(self, path: str) -> bool:
        return subprocess.run(["git", "-C", str(ROOT), "check-ignore", "-q", "--no-index", path]).returncode == 0

    def test_the_skill_is_source_and_local_state_is_not(self) -> None:
        for path in DOCUMENTS:
            self.assertFalse(self.ignored(path.relative_to(ROOT).as_posix()), path.name)
        for path in (".claude/worktrees/x/file", ".claude/settings.local.json", ".claude/settings.json",
                     ".claude/memory/note.md"):
            self.assertTrue(self.ignored(path), path)


if __name__ == "__main__":
    unittest.main()
