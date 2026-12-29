#!/usr/bin/env bash
# public-tree-check: is this tree fit to be published?
#
#   scripts/public-tree-check.sh
#       the structural check of this checkout's tracked files. It needs no private words, so CI runs it.
#   scripts/public-tree-check.sh --root PROFILE
#       the same, and also the word check: no file may hold one of the words in PROFILE/public-tree.json
#   scripts/public-tree-check.sh [--root PROFILE] --tree DIR --expect-zero
#       the same for every file under DIR (an export or a clone) instead of this checkout
#   scripts/public-tree-check.sh --root PROFILE --list [--tree DIR]
#       print "<mentions><tab><path>" for every file that holds a word, and exit 0
#
# WHY. This app grew as one person's private app. Publishing it must not publish their papers, their seed
# files, their signing team or their name, and a later commit must not bring one of them back. The word
# check is ported from the same author's fleet (scripts/public-tree-check.sh there), which proved two
# things this keeps: count every mention rather than matching lines, and refuse input that cannot be
# trusted rather than report a clean tree.
#
# THE STRUCTURAL CHECK fails on:
#   PDF          a .pdf, or a file that starts as one. The exceptions are named: a Sample*.pdf or
#                resume/resume.pdf under template/ of at most 4 KB, and the app's DemoResume.pdf
#   SEED         PersonalPlan.json, CardsPersonal.json, PersonalResume*, PropertyPlan.jpg, plan.json, cards.json
#   PROFILE      profile.json, build.json, Hub.local.json, public-tree.json, connection.json, facts.json,
#                resume.tex
#   PRIVATE      anything under PersonalDocuments/, PersonalResume/ or Private/, or Xcode's xcuserdata/
#   BACKUP       *.hubbackup
#   AGENT        anything under a .claude/ folder but the repository's own .claude/skills/: an agent's
#                settings, memory and worktrees are one person's (29 Dec 2026)
#   VIDEO        a video that is not the fictional demo clip
#   PROVISION    a provisioning profile
#   KEY          .p12, .pfx, .p8, .pem, .key, .cer, or the text of a private key
#   TEAM-ID      an Apple team id in a build setting, a plist, a signing identity or a Keychain group.
#                These placeholders are not team ids: YOURTEAMID ABCDE12345 TEAMID1234 XXXXXXXXXX
#                ZZZZZ99999 LOCAL00000 0000000000 1234567890
#   USER-PATH    an absolute path into a user's home on a Mac
#   TOKEN        the shape of a GitHub, Anthropic, Google, AWS or Slack access token
#   EMAIL        an address at a personal mail provider; invented ones use example domains
#   GPS          a picture whose Exif data says where it was taken
# TEAM-ID, USER-PATH, KEY, TOKEN and EMAIL are also read inside zip containers and compressed PDF streams.
# template/ holds an invented profile, so SEED, PROFILE and TEAM-ID do not apply under it; everything
# else does.
#
# THE WORD CHECK reads PROFILE/public-tree.json, which stays outside the repository:
#   {"private":  ["Private/", "notes.md"],   paths that never leave the owner's copy (a trailing "/" is a
#                                            directory). Skipped in a checkout; a hit in a --tree.
#    "words":    ["<surname>", "<street>"],  what identifies the owner, four characters or more, matched as
#                                            fixed strings without regard to case
#    "allowed":  ["<handle>"],               optional: a handle or reverse-DNS id that may stand although a
#                                            word is inside it
#    "expected": {"LICENSE": 1}}             optional: a file that names the owner on purpose, with the
#                                            exact number of mentions
# Every mention counts, in file contents and in paths, also inside zip containers (.xlsx) and across a
# line continuation. Only the count and the path are printed, never the line. A word drawn in a picture or
# spoken in a video is not seen: look at screenshots before adding them.
#
# Exit status: 0 nothing found; 1 something found; 3 wrong usage or input the check cannot trust.
set -u
command -v python3 >/dev/null 2>&1 || { echo "public-tree-check: python3 is not on PATH" >&2; exit 3; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 3
# -I: the tree being checked is untrusted; a file named json.py in it must not be imported.
exec python3 -I - "$HERE" "$@" <<'PY'
import io, json, os, re, subprocess, sys, zipfile, zlib

PROG = "public-tree-check"
PLACEHOLDER_TEAMS = {"YOURTEAMID", "ABCDE12345", "TEAMID1234", "XXXXXXXXXX", "ZZZZZ99999",
                     "LOCAL00000", "0000000000", "1234567890"}
# Fictional PDFs the public tree carries on purpose: the template profile's hand-written one-page samples
# and the invented demo resume. The size caps are far below any scanned or printed paper of a person
# (the template's samples were 657 to 686 bytes on 2026-12-27, the demo resume 27 KB).
FICTIONAL_PDFS = [(re.compile(r"^template/(.*/)?(Sample[^/]*|resume/resume)\.pdf$"), 4 * 1024),
                  (re.compile(r"^[^/]+/Resources/DemoResume\.pdf$"), 64 * 1024)]
SEEDS = {"personalplan.json", "cardspersonal.json", "propertyplan.jpg", "plan.json", "cards.json"}
PROFILE_FILES = {"profile.json", "build.json", "hub.local.json", "public-tree.json", "connection.json",
                 "facts.json", "resume.tex"}
PRIVATE_DIRS = {"personaldocuments", "personalresume", "private", "xcuserdata"}
KEY_EXTENSIONS = {".p12", ".pfx", ".p8", ".pem", ".key", ".cer"}
ZIP_LIMIT = 64 * 1024 * 1024

TEAM = rb"([A-Z0-9]{10})(?![A-Za-z0-9])"
TEAM_PATTERNS = [re.compile(p) for p in (
    # DEVELOPMENT_TEAM = X, DEVELOPMENT_TEAM[sdk=...] = X, DevelopmentTeam = X, TEAM_ID=X, "team": "X"
    rb"(?:DEVELOPMENT_TEAM|DevelopmentTeam|TEAM_ID|TeamIdentifier|teamID|team_id|\"team\"|'team')"
    rb"(?:\[[^\]\n]*\])?[\"']?\s*[:=]\s*[\"']?" + TEAM,
    # <key>teamID</key><string>X</string>, with or without an <array> between
    rb"<key>(?:teamID|TeamIdentifier|DevelopmentTeam|com\.apple\.developer\.team-identifier)</key>"
    rb"\s*(?:<array>\s*)?<string>" + TEAM,
    # a signing identity: "Apple Development: A Name (X)"
    rb"(?:Apple|iPhone) (?:Development|Distribution): [^\"\n]{0,200}?\(" + TEAM + rb"\)",
    # a Keychain group or application identifier: X.com.example.app
    rb"(?<![A-Za-z0-9_])([A-Z0-9]{10})\.(?:com|io|org|net|dev|app|in|co|me)\.[A-Za-z0-9-]",
)]
USER_PATH = re.compile(rb"(?<![A-Za-z0-9._-])/Users/[A-Za-z0-9._-]+")
PRIVATE_KEY = re.compile(rb"-----BEGIN [A-Z ]*PRIVATE KEY-----")
TOKEN = re.compile(rb"(?<![A-Za-z0-9_-])(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{60,}|sk-ant-[A-Za-z0-9_-]{40,}"
                   rb"|AIza[A-Za-z0-9_-]{35}|AKIA[A-Z0-9]{16}|xox[abpr]-[0-9]{6,}-[A-Za-z0-9-]{10,})")
PERSONAL_EMAIL = re.compile(rb"[A-Za-z0-9._%+-]+@(?:gmail|googlemail|outlook|hotmail|live|yahoo|icloud|me|mac|proton|protonmail"
                            rb"|rediffmail|aol|zoho)\.(?:com|in|co\.in|co\.uk|me|ch)(?![A-Za-z0-9.-])", re.I)


def die(message):
    print(f"{PROG}: {message}", file=sys.stderr)
    sys.exit(3)


def usage(stream):
    print("usage: public-tree-check.sh [--root PROFILE] [--tree DIR [--expect-zero]] [--list]", file=stream)


def arguments(argv):
    options = {"root": None, "tree": None, "list": False}
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("--root", "--tree"):
            if i + 1 >= len(argv) or argv[i + 1].startswith("--"):
                usage(sys.stderr)
                die(f"{arg} needs a value")
            options[arg[2:]] = argv[i + 1]
            i += 2
            continue
        if arg == "--list":
            options["list"] = True
        elif arg in ("-h", "--help"):
            usage(sys.stdout)
            sys.exit(0)
        elif arg != "--expect-zero":  # zero mentions is the only verdict; the flag says so at the call
            usage(sys.stderr)
            die(f"unknown argument '{arg}'")
        i += 1
    if options["list"] and not options["root"]:
        die("--list needs --root: without a profile there are no words to list")
    return options


# ── The files ──────────────────────────────────────────────────────────────

def walk(top):
    """Every file and symlink under top, .git left out."""
    def fail(error):
        die(f"cannot list {error.filename}: {error.strerror}")
    for folder, dirs, files in os.walk(top, onerror=fail):
        links = [d for d in dirs if os.path.islink(os.path.join(folder, d))]
        dirs[:] = sorted(d for d in dirs if d != ".git" and d not in links)
        for name in files + links:
            if name != ".git":
                yield os.path.relpath(os.path.join(folder, name), top)


def tracked(top):
    """Tracked files of a git work tree, or every file of a plain folder."""
    if not os.path.exists(os.path.join(top, ".git")):
        return list(walk(top))
    listed = subprocess.run(["git", "-C", top, "ls-files", "-z"], capture_output=True)
    if listed.returncode:
        die(f"git cannot list {top}: {listed.stderr.decode(errors='replace').strip()}")
    return [os.fsdecode(p) for p in listed.stdout.split(b"\0") if p]


def read(path):
    """A file's bytes; a symlink's target text, never the file it points at."""
    try:
        if os.path.islink(path):
            return os.fsencode(os.readlink(path))
        if not os.path.isfile(path):
            die(f"{path} is not a regular file")
        with open(path, "rb") as handle:
            return handle.read()
    except OSError as error:
        die(f"cannot read {path}: {error.strerror}")


# ── The profile's words ────────────────────────────────────────────────────

def relative(path):
    parts = path.rstrip("/").split("/")
    return bool(path) and not path.startswith("/") and all(p not in ("", ".", "..") for p in parts)


# The invented word file the public tree ships.
INVENTED = "template/profile/public-tree.json"


def manifest(root):
    path = os.path.join(root, "public-tree.json")
    if not os.path.isfile(path):
        die(f"no {path}")
    try:
        with open(path, "rb") as handle:
            data = json.load(handle)
    except (ValueError, OSError) as error:
        die(f"cannot read {path}: {error}")

    def strings(value):
        return isinstance(value, list) and all(isinstance(v, str) for v in value)

    if not (isinstance(data, dict) and strings(data.get("private")) and strings(data.get("words"))):
        die(f'{path} needs "private" and "words", each a list of strings')
    allowed, expected = data.get("allowed", []), data.get("expected", {})
    if not strings(allowed):
        die(f'{path}: "allowed" must be a list of strings')
    if not (isinstance(expected, dict) and all(
            relative(k) and type(v) is int and v >= 1 for k, v in expected.items())):
        die(f'{path}: "expected" must be an object of "<file>": <mentions, a whole number from 1>')
    if not all(relative(p) for p in data["private"]):
        die(f'{path}: "private" holds relative paths inside the tree')

    words = sorted({w.strip().encode().lower() for w in data["words"] if w.strip()})
    if not words:
        die(f"{path} lists no words, so the word check would pass trivially")
    for word in words:
        # A short word matches by accident (a three letter name is inside many words).
        if len(word.decode()) < 4:
            die(f"the word '{word.decode()}' is under four characters; it would match by accident")

    # An allowed name must hold a word and be longer than it, and is one token or a reverse-DNS id:
    # anything looser ("name.", a full name, a mail domain) would hide far more than it says.
    tlds = {"com", "org", "net", "io", "dev", "app", "me"}
    names = []
    for name in (a.strip() for a in allowed if a.strip()):
        parts = name.split(".")
        token = re.fullmatch(r"[A-Za-z0-9_-]+", name)
        identifier = (len(parts) >= 3 and all(re.fullmatch(r"[A-Za-z0-9_-]+", p) for p in parts)
                      and parts[0].lower() in tlds and parts[-1].lower() not in tlds)
        if not (token or identifier):
            die(f'"allowed" lists {name}: a name is one token, or a reverse-DNS identifier (io.github.x.tool)')
        low = name.encode().lower()
        if low in words:
            die(f'"allowed" lists {name}, which is itself a word: remove the word instead')
        if not any(w in low for w in words):
            die(f'"allowed" lists {name}, which holds no word and so allows nothing: remove it')
        names.append(low)
    return {"path": os.path.realpath(path), "words": words, "allowed": names,
            "expected": expected, "private": data["private"], "raw": read(path)}


def is_private(path, private):
    return any(path.startswith(p) if p.endswith("/") else path == p for p in private)


def views(content, path):
    """The byte strings a file's words could be read from."""
    out = [content]
    if content.startswith(b"PK\x03\x04"):
        try:
            with zipfile.ZipFile(io.BytesIO(content)) as archive:
                if sum(i.file_size for i in archive.infolist()) > ZIP_LIMIT:
                    die(f"{path}: the archive unpacks past {ZIP_LIMIT} bytes; it cannot be checked")
                for info in archive.infolist():
                    out.append(info.filename.encode() + b"\n" + archive.read(info))
        except (zipfile.BadZipFile, RuntimeError, NotImplementedError, zlib.error) as error:
            die(f"{path}: cannot read inside the archive ({error})")
    elif content.startswith(b"%PDF-"):
        for match in re.finditer(rb"stream\r?\n(.*?)endstream", content, re.S):
            try:
                out.append(zlib.decompressobj().decompress(match.group(1), ZIP_LIMIT))
            except zlib.error:
                pass  # not a compressed stream; the raw bytes are already searched
    return out


def mentions(content, path, names):
    words = names["words"]
    pattern = re.compile(b"|".join(re.escape(w) for w in sorted(words, key=lambda w: (-len(w), w))))

    def count(text):
        # A word split by a backslash at a line's end (shell, Python) is still the word.
        hay = re.sub(rb"\\\r?\n", b"", text).lower()
        spans = []
        for name in names["allowed"]:
            at = hay.find(name)
            while at >= 0:
                spans.append((at, at + len(name)))
                at = hay.find(name, at + 1)
        return sum(1 for m in pattern.finditer(hay)
                   if not any(s <= m.start() and m.end() <= e for s, e in spans))

    total = count(os.fsencode(path))
    for view in views(content, path):
        found = count(view)
        if b"\0" in view:  # UTF-16 text reads as letters with NULs between them
            found = max(found, count(view.replace(b"\0", b"")))
        total += found
    return total


# ── The structural check ───────────────────────────────────────────────────

def located(content):
    """Whether a picture's Exif data has a GPS block (tag 0x8825 in its first directory)."""
    if not content.startswith((b"\xff\xd8\xff", b"\x89PNG", b"II*\0", b"MM\0*")) and content[4:8] != b"ftyp":
        return False
    for match in re.finditer(rb"II\*\0|MM\0\*", content):
        at = match.start()
        order = "little" if content[at:at + 2] == b"II" else "big"
        directory = at + int.from_bytes(content[at + 4:at + 8], order)
        entries = int.from_bytes(content[directory:directory + 2], order)
        for i in range(min(entries, 200)):
            entry = directory + 2 + 12 * i
            if int.from_bytes(content[entry:entry + 2], order) == 0x8825:
                return True
    return False


def structural(path, content):
    kinds = []
    low = path.lower()
    parts = low.split("/")
    base, extension = parts[-1], os.path.splitext(parts[-1])[1]
    template = parts[0] == "template"
    if ".claude" in parts and not (parts[:2] == [".claude", "skills"] and len(parts) > 2):
        kinds.append("AGENT")
    if extension == ".pdf" or content.startswith(b"%PDF-"):
        if not any(rule.match(path) and len(content) <= cap for rule, cap in FICTIONAL_PDFS):
            kinds.append("PDF")
    if not template and (base in SEEDS or base.startswith("personalresume")):
        kinds.append("SEED")
    if base == "hub.local.json" or (not template and base in PROFILE_FILES):
        kinds.append("PROFILE")
    if any(p in PRIVATE_DIRS for p in parts[:-1]):
        kinds.append("PRIVATE")
    if extension == ".hubbackup":
        kinds.append("BACKUP")
    if extension in (".mp4", ".mov", ".m4v") and base != "demowalkthrough.mp4":
        kinds.append("VIDEO")
    if extension in (".mobileprovision", ".provisionprofile"):
        kinds.append("PROVISION")
    inside = views(content, path)
    if extension in KEY_EXTENSIONS or any(PRIVATE_KEY.search(v) for v in inside):
        kinds.append("KEY")
    if not template and any(m.group(1).decode() not in PLACEHOLDER_TEAMS
                            for v in inside for p in TEAM_PATTERNS for m in p.finditer(v)):
        kinds.append("TEAM-ID")
    for kind, pattern in (("USER-PATH", USER_PATH), ("TOKEN", TOKEN), ("EMAIL", PERSONAL_EMAIL)):
        if any(pattern.search(v) for v in inside):
            kinds.append(kind)
    if located(content):
        kinds.append("GPS")
    return kinds


def main():
    here, argv = sys.argv[1], sys.argv[2:]
    options = arguments(argv)
    tree = options["tree"]
    if tree is not None and not os.path.isdir(tree):
        die(f"--tree {tree} is not a directory")
    top = os.path.abspath(tree) if tree is not None else here
    names = None
    if options["root"] is not None:
        if not os.path.isdir(options["root"]):
            die(f"--root {options['root']} is not a directory")
        names = manifest(options["root"])
    # A tree about to be published is read whole; a checkout is its tracked files.
    files = sorted(walk(top) if tree is not None else tracked(top))
    if not files:
        die(f"no files under {top}: an empty tree proves nothing")

    problems, counted, checked = [], {}, 0
    for path in files:
        full = os.path.join(top, path)
        if not os.path.lexists(full):  # tracked, deleted and not yet staged
            continue
        private = names is not None and is_private(path, names["private"])
        if private and tree is None:  # the owner's own copy: these never leave it
            continue
        content = read(full)
        checked += 1
        problems += [(kind, path) for kind in structural(path, content)]
        if private:
            problems.append(("PRIVATE", path))
        # The word file in use names every word by itself. So does the export's copy of the invented
        # one, and only that one: a private word file that strayed into a tree is still counted.
        own = names is not None and (os.path.realpath(full) == names["path"] or (
            path == INVENTED and names["path"].endswith("/" + INVENTED) and content == names["raw"]))
        if names is not None and not own:
            found = mentions(content, path, names)
            if found:
                counted[path] = found

    if options["list"]:
        for path, found in sorted(counted.items()):
            print(f"{found}\t{path}")
        return 0

    if names is not None:
        for path, want in names["expected"].items():
            have = counted.get(path, 0)
            if have < want:
                die(f'{path} has {have} mention(s) and "expected" declares {want}: correct the declaration')
            if have == want:
                del counted[path]

    problems = sorted(set(problems))
    for kind, path in problems:
        print(f"  {kind:<10}{path}")
    for path, found in sorted(counted.items()):
        print(f"  MENTION   {path} ({found})")
    scope = "structure and words" if names is not None else "structure only; no --root, so no words were checked"
    total = len(problems) + len(counted)
    if total:
        print(f"{PROG}: {total} problem(s) in {checked} files ({scope})")
        return 1
    print(f"{PROG}: clean, {checked} files ({scope})")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except BaseException as error:  # a check that broke has proved nothing
        die(f"failed: {type(error).__name__}: {error}")
PY
