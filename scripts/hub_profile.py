#!/usr/bin/env python3
"""Start a Hub profile folder, or check one before it goes to the phone or a build.

  python3 scripts/hub_profile.py init <dir>    write the template (invented content) into an empty folder
  python3 scripts/hub_profile.py check <dir>   say what is there and what is wrong with it
  python3 scripts/hub_profile.py leftovers <dir> [--names-only]   list what is still the template's

The folder is described in its own README (template/profile/README.md). `check` prints file names and counts,
and where a value is at fault it can name an identifier from build.json or a document from the plan; it never
prints an amount. Read its output before pasting it into a bug report. The names and limits are the
app's (Core/Sources/HubCore/ProfileFolder.swift). The plan is checked field by field against the rules the app
applies when it loads one (scripts/plan_schema.py; docs/PLAN-FORMAT.md says what each field takes), and
build.json against the generator's (scripts/hub_identity.py).

`check` passes the untouched template, so it cannot tell a half-edited folder from a finished one.
`leftovers` can: it lists each value of the plan, cards and settings files that is still the template's, each
file that is still a template file, and the lines of text files and updates that hold its words. A figure of
yours that happens to match is listed too: confirm each line. `--names-only` leaves the values out, so that a
figure you keep to yourself is not printed. It exits 0 whatever it finds.

A file iCloud has evicted is reported as not checked and does not fail the check; only a real fault does.
"""
from __future__ import annotations

import errno
import json
import os
import re
import shutil
import sys
import unicodedata
from collections.abc import Iterator
from pathlib import Path
from urllib.parse import urlsplit

# Isolated mode (python3 -I) leaves this script's own folder off the path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import plan_schema
from hub_identity import EXAMPLE_ID, EXAMPLE_TEAMS, identity

TEMPLATE = Path(__file__).resolve().parent.parent / "template" / "profile"

MB = 1_000_000
LIMITS = {"text": 100_000, "plan": 10 * MB - 1, "cards": 5 * MB, "update": MB, "document": 50 * MB,
          "media": 1000 * MB, "resume": 10 * MB, "photo": 24 * MB, "total": 2000 * MB}
MOST = {"updates": 50, "documents": 100, "media": 20, "photos": 500, "versions": 400}
VIDEOS = (".mp4", ".mov", ".m4v")
PICTURES = (".jpg", ".jpeg", ".png")
RESUME = ("facts.json", "name.txt", "resume.pdf", "resume.tex")
RESUME_INDEX = "resume/index.json"
# HubArea's words (Core/Sources/HubCore/HubAreas.swift), and the largest amount Hub stores (AmountLimit).
AREAS = ("home", "money", "health", "homeLoan", "cards", "investments", "tax", "heldMoney", "jobSwitch")
AMOUNT = 1e12
CARD_LISTS = ("profiles", "maskTerms", "transactions", "statements", "ruleOverrides", "quarantinedOverrides")
OPERATIONS = ("test", "replace", "add", "remove")
SHEET = re.compile(r"https://script\.google\.com/macros/s/[A-Za-z0-9_\-]+/exec")
PLAN = "plan/PersonalPlan.json"
# Folders where a file under another name is read by nothing, so a misspelt one would pass unnoticed.
NAMED = {"plan": ("PersonalPlan.json",), "cards": ("CardsPersonal.json",), "hub": ("connection.json",),
         "resume": RESUME + ("index.json",)}
# A profile carries addresses and settings. A private key never belongs in it.
KEY_FILES = (".p12", ".pfx", ".pem", ".key", ".p8")
SIGNING_FILES = ("appProfile", "widgetProfile", "appEntitlements", "widgetEntitlements")


class Report:
    def __init__(self, root: Path) -> None:
        self.root = root
        self.errors: list[str] = []
        self.notes: list[str] = []
        self.lines: list[str] = []
        self.total = 0
        self.waiting: set[str] = set()

    def error(self, path: str, why: str) -> None:
        self.errors.append(f"error: {path}: {why}")

    def in_cloud(self, path: str) -> None:
        if path not in self.waiting:
            self.waiting.add(path)
            self.notes.append(f"note: {path}: still in iCloud, not checked")

    def unreadable(self, path: str, problem: OSError) -> None:
        # macOS answers EDEADLK for a file iCloud has evicted and will not fetch for this process.
        if problem.errno == errno.EDEADLK:
            self.in_cloud(path)
        else:
            self.error(path, "could not be read")

    def read(self, path: str, file: Path, count: int = -1) -> bytes | None:
        try:
            with file.open("rb") as handle:
                return handle.read(count)
        except OSError as problem:
            self.unreadable(path, problem)
            return None

    def absent(self, path: str, otherwise: object) -> object:
        """What a summary line says for a part that gave nothing."""
        return "not checked" if path in self.waiting else otherwise

    def file(self, path: str, limit: str) -> Path | None:
        """A known file, or None when it is absent or may not be read."""
        target = self.root / path
        walked = self.root
        for part in Path(path).parts:
            walked = walked / part
            if walked.is_symlink():
                self.error(path, "a link, which the app does not follow")
                return None
        if not target.is_file():
            if (target.parent / f".{target.name}.icloud").is_file():
                self.in_cloud(path)
            return None
        size = target.stat().st_size
        if size > LIMITS[limit]:
            self.error(path, "too large")
            return None
        self.total += size
        return target

    def folder(self, path: str, limit: str, accepts, wrong: str, most: str) -> list[Path]:
        directory = self.root / path
        if directory.is_symlink():
            self.error(path, "a link, which the app does not follow")
            return []
        if not directory.is_dir():
            return []
        found: list[Path] = []
        try:
            entries = sorted(directory.iterdir())
        except OSError as problem:
            self.unreadable(path, problem)
            return []
        for entry in entries:
            name = entry.name
            if name.startswith(".") and name.endswith(".icloud"):
                self.in_cloud(f"{path}/{name[1:-7]}")
                continue
            if name.startswith(".") or (entry.is_dir() and not entry.is_symlink()):
                continue
            where = f"{path}/{name}"
            if not plain_name(name):
                self.error(where, "the name has characters Hub does not accept")
            elif not accepts(name.lower()):
                self.error(where, wrong)
            elif len(found) >= MOST[most]:
                self.error(where, f"past the limit of {MOST[most]}")
            else:
                checked = self.file(where, limit)
                if checked:
                    found.append(checked)
        return found


def plain_name(name: str) -> bool:
    return (0 < len(name) <= 120 and name.strip() == name and "/" not in name and "\\" not in name
            and not any(unicodedata.category(c) in ("Cc", "Cf") for c in name))


def read_json(report: Report, path: str, file: Path) -> object | None:
    data = report.read(path, file)
    if data is None:
        return None
    try:
        return json.loads(data)
    except json.JSONDecodeError as problem:
        report.error(path, f"not JSON (line {problem.lineno}, column {problem.colno})")
    except (UnicodeDecodeError, ValueError):
        report.error(path, "not JSON")
    return None


def check_pdf(report: Report, path: str, file: Path) -> None:
    head = report.read(path, file, 5)
    if head is not None and head != b"%PDF-":
        report.error(path, "not a PDF")


def names(files: list[Path]) -> str:
    return f"{len(files)}" + (": " + ", ".join(f.name for f in files) if files else "")


def check_head(report: Report) -> None:
    file = report.file("profile.json", "text")
    if not file:
        return
    head = read_json(report, "profile.json", file)
    if head is None:
        return
    if not isinstance(head, dict) or head.get("format") != "hub-profile" or not isinstance(head.get("version"), int):
        report.error("profile.json", 'needs "format": "hub-profile" and a version number')
    elif head["version"] > 1:
        report.error("profile.json", "made for a newer Hub")


def check_plan(report: Report) -> tuple[list[str], dict | None]:
    """The names of the files the plan expects the folder to hold, and the plan when the app would load it."""
    file = report.file(PLAN, "plan")
    plan = read_json(report, PLAN, file) if file else None
    if plan is None:
        report.lines.append(f"plan: {report.absent(PLAN, 'none')}")
        return [], None
    found = plan_schema.check_plan(plan)
    for where, why in found.errors:
        report.error(f"{PLAN}: {where}", why)
    report.notes += [f"note: {PLAN}: {where}: {why}" for where, why in found.notes]
    if not isinstance(plan, dict):
        return [], None
    connections = plan.get("hubConnections")
    if not (isinstance(connections, dict)
            and all(name in connections for name in ("calendarsLeftAlone", "eventCalendarName", "reminderListByName"))):
        report.notes.append(f"note: {PLAN}: hubConnections lacks calendarsLeftAlone, eventCalendarName or "
                            "reminderListByName, so a new install reads what is missing as before they existed: the "
                            "calendar named Calendar, Family left alone, a list with Master Plan in its name")

    def rows(*path: str) -> list:
        value: object = plan
        for key in path:
            value = value.get(key) if isinstance(value, dict) else None
        return value if isinstance(value, list) else []

    report.lines.append(f"plan: 1 ({len(rows('financeWorkspace', 'roadmap', 'events'))} roadmap items, "
                        f"{len(rows('tasks'))} to-dos, {len(rows('pendingPatches'))} updates inside)")
    named = [d["bundledFile"] for d in rows("homeStatus", "documents")
             if isinstance(d, dict) and isinstance(d.get("bundledFile"), str)]
    return named, None if found.errors else plan


def try_update(report: Report, path: str, ops: list, plan: dict) -> None:
    """What the group would do to the folder's plan. A phone that already holds a plan keeps it on a rebuild,
    so a change reaches it only as a group: say which groups the folder's plan already holds."""
    tree, failed = plan_schema.apply(plan, ops)
    if failed is None:
        for where, why in plan_schema.check_plan(tree).errors:
            report.error(path, f"applied to {PLAN}, {where}: {why}")
        report.notes.append(f"note: {path} applies to {PLAN}: a new install starts without this change until "
                            "Apply a plan update is used")
    else:
        report.notes.append(f"note: {path} would be skipped against {PLAN} as written (operation {failed} does not "
                            "match): expected if the plan already holds the change, otherwise fix the test value")


ROW = re.compile(r"^((?:/[^/]+)*?/\d+)(?:/|$)")


def unpinned_row(ops: list) -> str | None:
    """The first list row an update changes or removes by its position with no earlier test on that row.

    Since 3.9 (29 Dec 2026) a to-do, payment, question or roadmap line can be deleted in the app, which moves
    every later row up one. "/tasks/3/notes" then names a different to-do unless the group first tests
    something of row 3, such as its id; with the test the phone skips the group instead.
    """
    pinned: set[str] = set()
    for op in ops:
        found = ROW.match(op["path"])
        if not found:
            continue
        row = found.group(1)
        if op["op"] == "test":
            pinned.add(row)
        elif op["op"] in ("replace", "remove") and row not in pinned:
            return row
    return None


# What an update cannot change: where events and reminders go is chosen on the phone, which keeps its own
# (HubConnections.keepingDestinations).
DEVICE_SETTINGS = ("calendarsLeftAlone", "eventCalendarName", "reminderListByName", "eventsFollowPick",
                   "reminderListID", "eventCalendarID")


def device_setting(ops: list) -> str | None:
    """The first place an update writes that the phone would keep as it is."""
    for op in ops:
        if op["op"] == "test":
            continue
        for name in DEVICE_SETTINGS:
            path = f"/hubConnections/{name}"
            # Clearing the calendar of a plan from before the settings is the one change a phone takes.
            if name == "eventCalendarID" and op.get("value", "") == "" and op["path"] == path:
                continue
            whole = op["path"] == "/hubConnections" and isinstance(op.get("value"), dict) and name in op["value"]
            if whole or op["path"] == path or op["path"].startswith(path + "/"):
                return path
    return None


def check_updates(report: Report, plan: dict | None) -> None:
    files = report.folder("plan/updates", "update", lambda n: n.endswith(".json"), "not a .json file", "updates")
    seen: set[str] = set()
    # A plan read back from a phone lists the groups it took, and a phone decides an id once
    # (PlanUpdate.swift): trying such a group on the plan again says nothing about what a phone would do.
    # Found 28 Dec 2026, when a base plan refreshed from a phone made three applied updates look like faults.
    recorded = plan.get("appliedPatches") if isinstance(plan, dict) else None
    decided = {row.get("id") for row in recorded if isinstance(row, dict)} if isinstance(recorded, list) else set()
    for file in files:
        path = f"plan/updates/{file.name}"
        group = read_json(report, path, file)
        if group is None:
            continue
        ops = group.get("ops") if isinstance(group, dict) else None
        if not (isinstance(group, dict) and isinstance(group.get("id"), str) and group["id"].strip()
                and isinstance(group.get("summary"), str) and isinstance(ops, list) and ops):
            report.error(path, "needs an id, a summary and at least one operation")
            continue
        if group["id"] in seen:
            report.error(path, "has the same id as another update; a phone applies an id once")
        seen.add(group["id"])
        for number, op in enumerate(ops, 1):
            if not (isinstance(op, dict) and op.get("op") in OPERATIONS and isinstance(op.get("path"), str)
                    and (op["path"] == "" or op["path"].startswith("/"))
                    and (op["op"] == "remove" or "value" in op)):
                report.error(path, f"operation {number} is not a test, replace, add or remove with its path and value")
                break
        else:
            setting = device_setting(ops)
            if setting:
                report.error(path, f"cannot change {setting}: a phone keeps its own. Choose it in Connections")
                continue
            unpinned = unpinned_row(ops)
            if unpinned:
                report.error(path, f"changes {unpinned} by position without a test on that row (its id, say): "
                                   "a row deleted in the app moves the later ones, and this would change another")
                continue
            if not any(op.get("op") == "test" for op in ops):
                report.notes.append(f"note: {path} checks nothing, so it would overwrite edits made on the phone")
            if group["id"] in decided:
                report.notes.append(f"note: {path} is already recorded in {PLAN}: a phone skips it, so it was not tried")
            elif plan is not None:
                try_update(report, path, ops, plan)
    report.lines.append(f"plan updates: {names(files)}")


def usable_numbers(value: object) -> bool:
    """No number past what Hub stores, as the app judges a cards file; a set-aside rule set is not read."""
    if isinstance(value, bool):
        return True
    if isinstance(value, (int, float)):
        return -AMOUNT <= value <= AMOUNT  # False for NaN and the infinities
    if isinstance(value, list):
        return all(usable_numbers(v) for v in value)
    if isinstance(value, dict):
        return all(k == "quarantinedOverrides" or usable_numbers(v) for k, v in value.items())
    return True


def safe_id(text: str) -> bool:
    """RoadmapEngine.isSafeID, which the app holds a card's id to."""
    return bool(re.fullmatch(r"[A-Za-z0-9._-]{1,80}", text)) and set(text) != {"."}


def amount(value: object) -> bool:
    return type(value) in (int, float) and 0 <= value <= AMOUNT


def check_cards(report: Report) -> None:
    path = "cards/CardsPersonal.json"
    file = report.file(path, "cards")
    seed = read_json(report, path, file) if file else None
    cards = isinstance(seed, dict) and isinstance(seed.get("profiles", []), list)
    profiles = seed.get("profiles", []) if cards else []
    if seed is not None:
        if not cards or any(seed.get(k) is not None and not isinstance(seed[k], list) for k in CARD_LISTS):
            report.error(path, "not a cards file")
        else:
            check_card_rows(report, path, seed, profiles)
    report.lines.append(f"cards: {report.absent(path, len(profiles))}")


def check_card_rows(report: Report, path: str, seed: dict, profiles: list) -> None:
    ids = [p.get("id") for p in profiles if isinstance(p, dict)]
    if (len(ids) != len(profiles) or not all(isinstance(i, str) and safe_id(i) for i in ids)
            or len(set(ids)) != len(ids)):
        report.error(path, "every card needs its own id: letters, digits, dot, dash or underscore, at most 80")
        return
    if any(not isinstance(p.get("productKey"), str) for p in profiles):
        report.error(path, "every card needs a productKey")
    if any(p.get("last4") is not None and not (isinstance(p["last4"], str) and re.fullmatch(r"\d{4}", p["last4"]))
           for p in profiles):
        report.error(path, "last4 must be four digits, written as text")
    for key, low, high in (("statementDay", 1, 31), ("cycleEndDay", 1, 31), ("dueOffsetDays", 0, 60)):
        if any(p.get(key) is not None and not (type(p[key]) is int and low <= p[key] <= high) for p in profiles):
            report.error(path, f"{key} must be a whole number from {low} to {high}")
    if any(p.get("creditLimitINR") is not None and not amount(p["creditLimitINR"]) for p in profiles):
        report.error(path, "creditLimitINR must be a number, not negative")
    for key, needs in (("transactions", ("id", "cardId", "date")), ("statements", ("id", "cardId"))):
        seen: set[str] = set()
        for row in seed.get(key) or []:
            if not (isinstance(row, dict) and all(isinstance(row.get(n), str) for n in needs)):
                report.error(path, f"every one of {key} needs {', '.join(needs)}")
                break
            if row["cardId"] not in ids:
                report.error(path, f"{key} has a row for a card the file does not hold")
                break
            if row["id"] in seen:
                report.error(path, f"two of {key} have the same id")
                break
            seen.add(row["id"])
            if key == "transactions" and not (plan_schema.a_day(row["date"]) and amount(row.get("amountINR"))):
                report.error(path, "every one of transactions needs a YYYY-MM-DD date and an amountINR, not negative")
                break
    for key in ("ruleOverrides", "quarantinedOverrides"):
        if any(not (isinstance(r, dict) and isinstance(r.get("productKey"), str) and isinstance(r.get("current"), dict))
               for r in seed.get(key) or []):
            report.error(path, f"every one of {key} needs a productKey and a current rule set")
    if not usable_numbers(seed):
        report.error(path, "has an amount too large to be real")


def check_settings(report: Report) -> None:
    path = "settings.json"
    file = report.file(path, "text")
    found = read_json(report, path, file) if file else None
    if found is not None:
        if not isinstance(found, dict):
            report.error(path, "not a JSON object")
        else:
            if set(found) - {"name", "hiddenAreas"}:
                report.notes.append(f"note: {path}: Hub reads only name and hiddenAreas")
            name = found.get("name")
            if name is not None and not (isinstance(name, str) and len(name) <= 100
                                         and not any(unicodedata.category(c) == "Cc" for c in name)):
                report.error(path, "name must be a short line of text")
            areas = found.get("hiddenAreas")
            if areas is not None and not (isinstance(areas, list) and all(a in AREAS for a in areas)):
                report.error(path, f"hiddenAreas must be a list from: {', '.join(AREAS)}")
    report.lines.append(f"settings: {report.absent(path, 'yes' if file else 'none')}")


def check_photos(report: Report, plan: dict | None) -> None:
    photos = report.folder("photos", "photo", lambda n: n.endswith(".jpg"), "not a .jpg picture", "photos")
    for file in photos:
        if not file.name.endswith(".jpg"):
            report.error(f"photos/{file.name}", "the app opens a repair photo only under a lower-case .jpg name")
    report.lines.append(f"repair photos: {len(photos)}")
    held = {f.name for f in photos} | {Path(p).name for p in report.waiting}
    snags = plan.get("snags") if isinstance(plan, dict) else None
    named = [n for s in snags or [] if isinstance(s, dict) for n in s.get("photoNames") or []]
    missing = [n for n in named if n not in held]
    if missing:
        report.notes.append(f"note: the plan names {len(missing)} repair photos the folder does not hold")


def check_resume_history(report: Report) -> None:
    files = report.folder("resume/versions", "resume", lambda n: n.endswith((".tex", ".pdf")),
                          "not a .tex or .pdf file", "versions")
    for file in files:
        if file.name.lower().endswith(".pdf"):
            check_pdf(report, f"resume/versions/{file.name}", file)
    file = report.file(RESUME_INDEX, "resume")
    found = read_json(report, RESUME_INDEX, file) if file else None
    if found is None:
        if files and not (report.root / RESUME_INDEX).exists():
            report.notes.append(f"note: resume/versions: not imported without {RESUME_INDEX}")
        return
    copies = found.get("copies") if isinstance(found, dict) else None
    ids = [c.get("id") for c in copies if isinstance(c, dict)] if isinstance(copies, list) else []
    if (not isinstance(copies, list) or len(ids) != len(copies) or len(set(map(str, ids))) != len(ids)
            or not all(isinstance(i, str) and re.fullmatch(r"[A-Za-z0-9-]{1,64}", i) for i in ids)
            or found.get("mainID") not in ids):
        report.error(RESUME_INDEX, "the copies need their own plain ids, and mainID must name one of them")
        return
    if not all(isinstance(c.get("fileName", ""), str) and "/" not in c.get("fileName", "")
               and not c.get("fileName", "").startswith(".") for c in copies):
        report.error(RESUME_INDEX, "a copy's fileName must be one plain file name")
    held = {f.name for f in files} | {Path(p).name for p in report.waiting}
    wanted = [f"{c['id']}.{ext}" for c in copies for ext, key in (("tex", "hasTex"), ("pdf", "hasPDF")) if c.get(key)]
    if any(name not in held for name in wanted):
        report.error(RESUME_INDEX, "names a copy whose file is missing from resume/versions")
    report.lines.append(f"résumé copies: {len(copies)}")


def check_files(report: Report, named: list[str]) -> None:
    documents = report.folder("documents", "document", lambda n: n.endswith(".pdf"), "not a PDF", "documents")
    for file in documents:
        check_pdf(report, f"documents/{file.name}", file)
    media = report.folder("media", "media", lambda n: n.endswith(VIDEOS + PICTURES), "not a video or a picture", "media")
    report.lines.append(f"documents: {names(documents)}")
    report.lines.append(f"videos and pictures: {names(media)}")
    held = {f.name for f in documents + media} | {Path(p).name for p in report.waiting}
    for name in named:
        if name not in held:
            report.notes.append(f"note: the plan names {name}, which the folder does not hold")

    resume = [f for f in (report.file(f"resume/{n}", "text" if n == "name.txt" else "resume") for n in RESUME) if f]
    for file in resume:
        path = f"resume/{file.name}"
        if file.name == "resume.pdf":
            check_pdf(report, path, file)
        elif file.name == "facts.json":
            read_json(report, path, file)
        elif file.name in ("resume.tex", "name.txt"):
            data = report.read(path, file)
            try:
                if data is not None and not data.decode("utf-8"):
                    report.error(path, "empty")
            except UnicodeDecodeError:
                report.error(path, "not UTF-8 text")
    report.lines.append(f"résumé: {names(resume)}")


def safe_address(text: object) -> bool:
    if not isinstance(text, str):
        return False
    parts = urlsplit(text.strip())
    return (parts.scheme.lower() == "https" and bool(parts.hostname) and "@" not in parts.netloc
            and not parts.query and not parts.fragment)


def check_connection(report: Report) -> None:
    path = "hub/connection.json"
    file = report.file(path, "text")
    found = read_json(report, path, file) if file else None
    have = []
    if found is not None and not isinstance(found, dict):
        report.error(path, "not a JSON object")
    elif found:
        if set(found) - {"address", "sheetAddress"}:
            report.error(path, "may hold only address and sheetAddress; never put a token or a key in a profile")
        if found.get("address"):
            have.append("address")
            if not safe_address(found["address"]):
                report.error(path, "address must be a plain https address")
        if found.get("sheetAddress"):
            have.append("sheet address")
            if not SHEET.fullmatch(str(found["sheetAddress"])):
                report.error(path, "sheetAddress must be a script.google.com web app address")
    report.lines.append(f"hub: {report.absent(path, ', '.join(have) or 'none')}")


def check_build(report: Report) -> None:
    """build.json is read by the Mac build only (scripts/generate_project.py --profile)."""
    file = report.file("build.json", "text")
    build = read_json(report, "build.json", file) if file else None
    if build is None:
        report.lines.append(f"build settings: {report.absent('build.json', 'none (the app does not need them; a Mac build does)')}")
        return
    if not isinstance(build, dict):
        report.error("build.json", "not a JSON object")
        return
    signing = build.get("signing") or {}
    if not isinstance(signing, dict):
        report.error("build.json", "signing must be an object")
        return
    try:
        identity(build, "build.json", own=True)
    except SystemExit as problem:
        report.error("build.json", str(problem).removeprefix("build.json: "))
    check_signing(report, build, signing)
    report.lines.append("build settings: yes")


def check_signing(report: Report, build: dict, signing: dict) -> None:
    """signing and device are what release_personal.sh signs with. Naming a certificate says they are meant to
    be used; until then an untouched sample file is only pointed out, as Xcode signs without them."""
    name = str(signing.get("identity") or "")
    if "Example Person" in name or any(team in name for team in EXAMPLE_TEAMS):
        report.error("build.json", "signing.identity is the example: write your certificate's name "
                                   "(security find-identity -v -p codesigning lists them), or leave it empty")
    for key in SIGNING_FILES:
        value = signing.get(key)
        if not value:
            continue
        file = signing_path(report.root, str(value))
        if not file.is_file():
            report.notes.append(f"note: build.json: signing.{key} names a file that is not there; a Mac build needs it")
            continue
        if not (key.endswith("Entitlements") and build.get("team")):
            continue
        data = report.read(f"build.json: signing.{key}", file) or b""
        if EXAMPLE_ID.encode() in data or any(team.encode() in data for team in EXAMPLE_TEAMS):
            why = (f"signing.{key} still holds the example team or ids: write your team, bundleId and Keychain "
                   "groups into that file")
            if name:
                report.error("build.json", why)
            else:
                report.notes.append(f"note: build.json: {why} before release_personal.sh")
    device = build.get("device")
    udid = str((device if isinstance(device, dict) else {}).get("udid") or "")
    if udid and set(udid) <= {"0", "-"}:
        report.notes.append("note: build.json: device.udid is the example; only the printed install command uses it")


def signing_path(root: Path, value: str) -> Path:
    """A path in build.json: absolute, from the home folder (~/), or inside the profile."""
    path = Path(os.path.expanduser(value))
    return path if path.is_absolute() else root / path


def check_strays(report: Report) -> None:
    for folder, known in NAMED.items():
        directory = report.root / folder
        if directory.is_symlink() or not directory.is_dir():
            continue
        try:
            entries = sorted(directory.iterdir())
        except OSError:
            continue  # reported by the check that reads this folder
        for entry in entries:
            if entry.is_file() and not entry.name.startswith(".") and entry.name not in known:
                report.notes.append(f"note: {folder}/{entry.name}: Hub does not read this file; it reads "
                                    f"{', '.join(known)}")


def check_keys(report: Report) -> None:
    for directory, _, files in os.walk(report.root):
        for name in files:
            if name.lower().endswith(KEY_FILES):
                report.error((Path(directory) / name).relative_to(report.root).as_posix(),
                             "a private key does not belong in a profile; keep it in the Keychain")


def check(root: Path) -> int:
    if not root.is_dir():
        print("error: that is not a folder")
        return 1
    report = Report(root)
    check_head(report)
    named, plan = check_plan(report)
    check_updates(report, plan)
    check_cards(report)
    check_files(report, named)
    check_resume_history(report)
    check_photos(report, plan)
    check_settings(report)
    check_connection(report)
    check_build(report)
    check_strays(report)
    check_keys(report)
    if report.total > LIMITS["total"]:
        report.error(".", "the folder is larger than the app imports")
    holds = any(report.root.joinpath(p).exists() for p in (
        "plan/PersonalPlan.json", "plan/updates", "cards/CardsPersonal.json", "documents", "media", "photos",
        "resume", "settings.json", "hub/connection.json"))
    if not holds and not report.waiting:
        report.error(".", "nothing here that Hub reads")
    print("\n".join(report.lines + report.notes + report.errors))
    if report.errors:
        print(f"{len(report.errors)} problem(s)")
    else:
        print(f"ok, {len(report.waiting)} still in iCloud and not checked" if report.waiting else "ok")
    return 1 if report.errors else 0


def init(root: Path) -> int:
    if root.exists() and (not root.is_dir() or any(p.name != ".DS_Store" for p in root.iterdir())):
        print("error: that folder already holds something; choose an empty or new one", file=sys.stderr)
        return 1
    shutil.copytree(TEMPLATE, root, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".DS_Store"))
    print("Wrote the template profile. Replace its invented content with your own, then:\n"
          "  python3 scripts/hub_profile.py check <that folder>")
    return 0


# Equal to the template's and no invention of it: what Hub's own Start fresh and starting settings hold, and
# the markers of the format.
APP_STARTS = {("mapURL", "https://maps.apple.com/"), ("durationDays", 100), ("incrementAllocationPercent", 100)}
FORMAT_KEYS = ("schemaVersion", "format", "version")
# The folder's guide, the build identity (empty in the template) and the entitlements a build starts from.
KEPT_AS_WRITTEN = re.compile(r"README\.md|build\.json|signing/.*|(.*/)?\.DS_Store")
TEXT_FILES = (".tex", ".txt", ".md", ".json")


def values(node: object, pointer: str = "", key: str = "") -> Iterator[tuple[str, str, object]]:
    """Every figure and word of a JSON document as (pointer, key, value). Zero, "" and true or false say
    nothing about anybody. A list of numbers is one value, or two shared weekdays would each be listed."""
    if isinstance(node, dict):
        for name, child in node.items():
            if not name.startswith("_"):
                yield from values(child, f"{pointer}/{name}", name)
    elif isinstance(node, list):
        if node and all(type(item) in (int, float) for item in node):
            yield pointer, key, tuple(node)
        else:
            for index, child in enumerate(node):
                yield from values(child, f"{pointer}/{index}", key)
    elif type(node) in (int, float, str) and node not in (0, ""):
        yield pointer, key, node


def leftovers(root: Path, names_only: bool = False) -> int:
    if not root.is_dir():
        print("error: that is not a folder")
        return 1
    # The words a choice field takes are the app's, so one that matches says less than a figure does; it is
    # listed to be confirmed all the same (the tax regime is one).
    chosen = {(field.name, word) for kind in plan_schema.TYPES for field in plan_schema.fields(kind)
              for word in (*field.words, *field.also)}
    originals: dict[str, bytes] = {}
    for file in sorted(TEMPLATE.rglob("*")):
        name = file.relative_to(TEMPLATE).as_posix()
        if file.is_file() and not KEPT_AS_WRITTEN.fullmatch(name):
            originals[name] = file.read_bytes()
    sizes = {len(data) for data in originals.values()}
    # Looked for line by line where values cannot be compared (29 Dec 2026: one line added to the template's
    # resume.tex took it off the list): its marker words, and what its sample update says.
    said = {value for name, data in originals.items() if name.startswith("plan/updates/")
            for _, key, value in values(json.loads(data))
            if key != "path" and isinstance(value, str) and len(value) >= 10 and (key, value) not in chosen}
    marks = re.compile("|".join([r"\b(?:sample[a-z]*|example|invented)\b", *map(re.escape, sorted(said))]), re.I)
    found: list[str] = []
    for directory, folders, files in os.walk(root):
        folders.sort()
        for file in sorted(Path(directory) / name for name in files):
            path = file.relative_to(root).as_posix()
            if KEPT_AS_WRITTEN.fullmatch(path):
                continue
            text = path.lower().endswith(TEXT_FILES)
            try:
                # A video is not read to find that it is no file of the template.
                if not text and path not in originals and file.stat().st_size not in sizes:
                    continue
                data = file.read_bytes()
            except OSError:
                found.append(f"{path}: could not be read, so not compared")
                continue
            copy = next((name for name, original in originals.items() if original == data), None)
            if copy:
                found.append(f"{path}: still the template's file {copy}")
            elif path in originals and path.endswith(".json") and not path.startswith("plan/updates/"):
                try:
                    mine, theirs = json.loads(data), json.loads(originals[path])
                    examples = {(key, value) for _, key, value in values(theirs)}
                    for pointer, key, value in values(mine):
                        if key in FORMAT_KEYS or (key, value) in APP_STARTS:
                            continue
                        if (key, value) in examples:
                            shown = "" if names_only else f": {json.dumps(value)}"
                            choice = " (a choice: confirm)" if (key, value) in chosen else ""
                            found.append(f"{path} {pointer}{shown}{choice}")
                        elif isinstance(value, str) and marks.search(value):
                            found.append(f"{path} {pointer}: holds a word of the template's")
                except (ValueError, RecursionError):
                    found.append(f"{path}: not JSON, so not compared")
            elif text:
                lines = data.decode("utf-8", "replace").splitlines()
                hits = [str(number) for number, line in enumerate(lines, 1) if marks.search(line)]
                if hits:
                    found.append(f"{path}: words of the template's on line(s) {', '.join(hits)}")
    print("\n".join(found + [
        "not compared: zeros, yes/no values, and a PDF or picture that was changed; confirm those by hand",
        f"{len(found)} to confirm: each holds something of the template's or equals it" if found
        else "nothing is still the template's"]))
    return 0


def main(argv: list[str]) -> int:
    names_only = "--names-only" in argv
    argv = [word for word in argv if word != "--names-only"]
    commands = {"init": init, "check": check, "leftovers": leftovers}
    if len(argv) != 2 or argv[0] not in commands or (names_only and argv[0] != "leftovers"):
        print(__doc__, file=sys.stderr)
        return 2
    root = Path(argv[1]).expanduser().absolute()
    return leftovers(root, names_only) if argv[0] == "leftovers" else commands[argv[0]](root)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
