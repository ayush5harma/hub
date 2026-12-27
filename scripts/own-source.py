#!/usr/bin/env python3
"""Records one release of Hub in its own AltStore-format source.

The source is site/apps.json, published by GitHub Pages as https://ayush5harma.github.io/hub/apps.json; Eider
and other sideloading apps read it. This puts a version first in the list with the size and SHA-256 of the IPA
attached to the release, pointing at that release asset. Give it the file the release actually carries: a
rebuild has another checksum, and installers refuse a mismatch. Running it again for a version replaces the
entry. Standard library only.

    scripts/own-source.py --version 3.2 --ipa Hub-3.2.ipa [--notes "What changed"] [--date 2026-12-28]
"""

import argparse
import datetime
import hashlib
import json
import plistlib
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUNDLE_ID = "io.github.ayush5harma.hub"
RELEASES = "https://github.com/ayush5harma/hub/releases/download"


def info_plist(ipa: Path) -> dict:
    with zipfile.ZipFile(ipa) as archive:
        names = [n for n in archive.namelist() if n.count("/") == 2 and n.endswith(".app/Info.plist")]
        if len(names) != 1:
            sys.exit(f"own-source.py: expected one Payload/<name>.app/Info.plist in {ipa.name}, found {len(names)}")
        return plistlib.loads(archive.read(names[0]))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", required=True)
    parser.add_argument("--ipa", required=True, type=Path)
    parser.add_argument("--notes", default="")
    parser.add_argument("--date", default=datetime.date.today().isoformat())
    parser.add_argument("--source", type=Path, default=ROOT / "site" / "apps.json")
    args = parser.parse_args()

    info = info_plist(args.ipa)
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        sys.exit(f"own-source.py: the IPA is {info.get('CFBundleIdentifier')}, not {BUNDLE_ID}")
    if info.get("CFBundleShortVersionString") != args.version:
        sys.exit(f"own-source.py: the IPA is version {info.get('CFBundleShortVersionString')}, not {args.version}")

    entry = {
        "version": args.version,
        "buildVersion": str(info.get("CFBundleVersion", "1")),
        "date": args.date,
        "localizedDescription": args.notes or f"Hub {args.version}.",
        "downloadURL": f"{RELEASES}/v{args.version}/Hub-{args.version}.ipa",
        "size": args.ipa.stat().st_size,
        "sha256": hashlib.sha256(args.ipa.read_bytes()).hexdigest(),
        "minOSVersion": str(info.get("MinimumOSVersion", "27.0")),
    }
    source = json.loads(args.source.read_text(encoding="utf-8"))
    apps = [app for app in source["apps"] if app["bundleIdentifier"] == BUNDLE_ID]
    if len(apps) != 1:
        sys.exit(f"own-source.py: {args.source} must list {BUNDLE_ID} exactly once")
    apps[0]["versions"] = [entry] + [v for v in apps[0]["versions"] if v["version"] != args.version]
    args.source.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"updated {args.source.name}: {args.version} ({entry['size']} bytes, sha256 {entry['sha256']})")


if __name__ == "__main__":
    main()
