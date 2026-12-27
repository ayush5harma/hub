#!/usr/bin/env bash
# Builds Hub in Release without signing and packs it as build/release/Hub-<version>.ipa, the file a release
# attaches and site/apps.json points at.
#
# Unsigned on purpose: whoever installs it signs it with their own Apple account (Eider, AltStore and the
# like). The public project is what gets built: no team, no Keychain group, no widget. The app is checked
# before it is packed, and nothing is written if it holds anything private.
#
# Usage: scripts/build-ipa.sh [VERSION] [--out <dir>] [--app <built Hub.app>]
#   VERSION  if given, the app must carry it
#   --app    check and pack an app already built, instead of building one
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="" OUT="$ROOT/build/release" APP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --app) APP="$2"; shift 2 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "build-ipa.sh: unknown argument $1" >&2; exit 2 ;;
    *) VERSION="$1"; shift ;;
  esac
done
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hub-ipa.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

if [ -z "$APP" ]; then
  python3 "$ROOT/scripts/generate_project.py"
  echo "building Hub for iOS, unsigned ..."
  xcodebuild \
    -project "$ROOT/Hub.xcodeproj" \
    -scheme Hub \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -derivedDataPath "$WORK/derived" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    -quiet build
  APP="$WORK/derived/Build/Products/Release-iphoneos/Hub.app"
fi
[ -f "$APP/Info.plist" ] || { echo "build-ipa.sh: no app at $APP" >&2; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Info.plist"; }
BUILT="$(plist CFBundleShortVersionString)"
[ -z "$VERSION" ] || [ "$VERSION" = "$BUILT" ] || {
  echo "build-ipa.sh: the app says version $BUILT, not $VERSION (MARKETING_VERSION in scripts/generate_project.py)" >&2
  exit 1
}
IPA="$OUT/Hub-$BUILT.ipa"
rm -f "$IPA"

mkdir -p "$WORK/stage/Payload"
STAGED="$WORK/stage/Payload/$(basename "$APP")"
# ditto keeps symlinks and permissions; an IPA is a zip with Payload/ at its root.
ditto "$APP" "$STAGED"
# A build that is not an archive keeps a debug map naming every source file by its full path, which carries
# the builder's account name.
EXECUTABLE="$STAGED/$(plist CFBundleExecutable)"
if file -b "$EXECUTABLE" | grep -q Mach-O; then
  xcrun strip -S -x "$EXECUTABLE" 2>/dev/null
  if grep -q -a -F "$ROOT/" "$EXECUTABLE"; then
    echo "build-ipa.sh: the executable still names this checkout's path" >&2
    exit 1
  fi
fi

# Nothing of the builder's may travel in a public file.
python3 -I - "$STAGED" <<'PY'
import plistlib
import re
import sys
from pathlib import Path

app = Path(sys.argv[1])
PUBLIC = {"CFBundleIdentifier": "io.github.ayush5harma.hub", "HubDataFolder": "Hub", "HubKeychainServicePrefix": "hub",
          "HubUpdateRepository": "ayush5harma/hub"}
# The two files of that kind the public tree itself ships, for the sample data.
SAMPLES = {"DemoWalkthrough.mp4", "DemoResume.pdf"}
NAMES = {"personalplan.json", "cardspersonal.json", "propertyplan.jpg", "build.json", "profile.json",
         "connection.json", "public-tree.json", "hub.local.json"}
ENDINGS = (".pdf", ".mp4", ".mov", ".m4v", ".mobileprovision", ".provisionprofile", ".hubbackup", ".p12",
           ".p8", ".pem", ".key", ".cer")
TEAM = re.compile(r"[A-Z0-9]{10}\.[A-Za-z$]")
found = []


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for item in value.values():
            yield from strings(item)
    elif isinstance(value, list):
        for item in value:
            yield from strings(item)


for path in sorted(app.rglob("*")):
    name, shown = path.name, path.relative_to(app).as_posix()
    low = name.lower()
    if path.is_symlink():
        found.append(f"{shown}: a link")
    elif low.endswith(".appex"):
        found.append(f"{shown}: an app extension (appex); the public IPA has no widget")
    elif path.is_file() and name not in SAMPLES and (low in NAMES or low.startswith("personalresume") or low.endswith(ENDINGS)):
        found.append(f"{shown}: a private file, or one that could be")
    elif path.is_file() and low.endswith(".plist"):
        try:
            values = plistlib.loads(path.read_bytes())
        except Exception:
            found.append(f"{shown}: not readable, so not checked")
            continue
        found += [f"{shown}: carries a team-prefixed name ({value})" for value in strings(values) if TEAM.match(value)]

info = plistlib.loads((app / "Info.plist").read_bytes())
for key, expected in PUBLIC.items():
    if info.get(key) != expected:
        found.append(f"Info.plist: {key} is {info.get(key)!r}, not the public {expected!r}")

if found:
    sys.exit("build-ipa.sh: not packed. The app holds:\n  " + "\n  ".join(found))
PY

mkdir -p "$OUT"
( cd "$WORK/stage" && /usr/bin/zip -qry "$WORK/packed.ipa" Payload )
mv "$WORK/packed.ipa" "$IPA"

SIZE="$(stat -f %z "$IPA")"
SHA="$(shasum -a 256 "$IPA" | awk '{print $1}')"
echo "ipa     $IPA"
echo "sha256  $SHA"
echo "size    $SIZE bytes"
echo "version $BUILT ($(plist CFBundleVersion)), minimum iOS $(plist MinimumOSVersion)"
