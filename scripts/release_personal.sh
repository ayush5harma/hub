#!/usr/bin/env bash
# Build and sign your own copy of Hub with your profile folder: your bundle id and team, your data bundled
# in the app. It works on an isolated copy of this tree, so the profile's files never enter the repository,
# and removes that copy afterwards. It stops before installing on a phone.
#
#   scripts/release_personal.sh --profile <dir> [--out <dir>]
#
# <dir>/build.json names the signing identity, provisioning profiles and entitlement files (paths are
# absolute, ~/..., or inside the profile). The signed app is kept in --out, default ~/.cache/hub-release,
# which should not be a synced folder: a sync service has turned app extensions into archives before.
set -euo pipefail

usage() { echo "usage: scripts/release_personal.sh --profile <dir> [--out <dir>]" >&2; exit 2; }
fail() { echo "release_personal: $*" >&2; exit 1; }

PROFILE=""
OUT="$HOME/.cache/hub-release"
while [ $# -gt 0 ]; do
  case "$1" in
    --profile) [ $# -ge 2 ] || usage; PROFILE="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || usage; OUT="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$PROFILE" ] || usage
[ -d "$PROFILE" ] || fail "the profile folder is not there"
PROFILE="$(cd "$PROFILE" && pwd -P)"
SOURCE="$(cd "${HUB_SRC:-$(dirname "$0")/..}" && pwd -P)"
[ -f "$PROFILE/build.json" ] || fail "the profile has no build.json (see its README)"

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd -P)"
# The signed app holds the profile's data.
case "$OUT/" in
  "$SOURCE"/*|"$PROFILE"/*) fail "--out must be outside this tree and outside the profile" ;;
esac

python3 -I "$SOURCE/scripts/hub_profile.py" check "$PROFILE" || fail "fix the profile first"

# One line per setting: identity, widget (yes/no), bundle id, device, app profile, app entitlements,
# widget profile, widget entitlements.
SETTINGS="$(python3 -I - "$PROFILE" <<'PY'
import json, os, sys
root = sys.argv[1]
build = json.load(open(os.path.join(root, "build.json")))
signing = build.get("signing") or {}
# As scripts/generate_project.py decides it: on by default when there is a team.
widget = build.get("widget", bool(build.get("team"))) is True

def need(value, name, hint=""):
    if not isinstance(value, str) or not value or "\n" in value:
        sys.exit(f"release_personal: build.json needs {name}{hint}")
    return value

def path(name):
    value = os.path.expanduser(need(signing.get(name), "signing." + name))
    full = value if os.path.isabs(value) else os.path.join(root, value)
    if not os.path.isfile(full):
        sys.exit(f"release_personal: signing.{name} names a file that is not there")
    return full

bundle = need(build.get("bundleId"), "bundleId", ", an id of your own such as com.yourname.hub")
print(need(signing.get("identity"), "signing.identity", " (security find-identity -v -p codesigning lists yours)"))
print("yes" if widget else "no")
print(bundle)
print((build.get("device") or {}).get("udid") or "")
print(path("appProfile"))
print(path("appEntitlements"))
print(path("widgetProfile") if widget else "")
print(path("widgetEntitlements") if widget else "")
# $(...) drops trailing empty lines, which would leave the reads below short.
print("end")
PY
)"
{
  read -r IDENTITY; read -r WIDGET; read -r BUNDLE_ID; read -r DEVICE
  read -r APP_PROFILE; read -r APP_ENTITLEMENTS; read -r WIDGET_PROFILE; read -r WIDGET_ENTITLEMENTS
} <<<"$SETTINGS"

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/hub-release-XXXXXXXX")"
trap 'rm -rf "$ROOT"' EXIT
SRC="$ROOT/src"; DERIVED="$ROOT/derived"; LOG="$OUT/build.log"

rsync -a --exclude '.git' --exclude 'DerivedData' --exclude '.build' --exclude '__pycache__' \
  --exclude '.hub-local' --exclude '*-local.xcodeproj' "$SOURCE/" "$SRC/"
# The generator says where it wrote each project; the last is the one carrying the profile.
GENERATED="$(cd "$SRC" && python3 scripts/generate_project.py --profile "$PROFILE")" || fail "the project was not generated"
echo "$GENERATED"
PROJECT="$(printf '%s\n' "$GENERATED" | sed -n 's/^Generated \(.*\.xcodeproj\) with .*/\1/p' | tail -n 1)"
[ -n "$PROJECT" ] && [ -d "$SRC/$PROJECT" ] || fail "could not find the generated project"
SCHEME=""
for file in "$SRC/$PROJECT"/xcshareddata/xcschemes/*.xcscheme; do
  [ -f "$file" ] && SCHEME="$(basename "$file" .xcscheme)" && break
done
[ -n "$SCHEME" ] || fail "the generated project has no scheme"

echo "Building (log: $LOG)"
xcodebuild build -project "$SRC/$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination generic/platform=iOS -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO >"$LOG" 2>&1 \
  || { tail -n 40 "$LOG" >&2; fail "the build failed"; }

APP=""
for app in "$DERIVED"/Build/Products/Release-iphoneos/*.app; do
  [ -d "$app" ] && APP="$app" && break
done
[ -n "$APP" ] || fail "the build made no app"
info() { /usr/libexec/PlistBuddy -c "Print $1" "$APP/Info.plist"; }
[ "$(info CFBundleIdentifier)" = "$BUNDLE_ID" ] \
  || fail "the app does not have the bundle id in build.json, so the profile was not applied; nothing was signed"

# The extension first: signing the app seals what is inside it.
EXTENSION=""
for extension in "$APP"/PlugIns/*.appex; do
  [ -d "$extension" ] && EXTENSION="$extension" && break
done
[ "$WIDGET" = yes ] || [ -z "$EXTENSION" ] || fail "the app has a widget that build.json does not ask for; nothing was signed"
if [ "$WIDGET" = yes ]; then
  [ -n "$EXTENSION" ] || fail "build.json asks for the widget but the app has none"
  cp "$WIDGET_PROFILE" "$EXTENSION/embedded.mobileprovision"
  codesign --force --sign "$IDENTITY" --entitlements "$WIDGET_ENTITLEMENTS" --timestamp=none "$EXTENSION"
fi
cp "$APP_PROFILE" "$APP/embedded.mobileprovision"
codesign --force --sign "$IDENTITY" --entitlements "$APP_ENTITLEMENTS" --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

BUILD="$(info CFBundleVersion)"
KEPT="$OUT/Hub-build$BUILD.app"
rm -rf "$KEPT"
cp -R "$APP" "$KEPT"

count() { find "$KEPT" -maxdepth 1 -name "$1" | wc -l | tr -d ' '; }
echo "build=$BUILD"
echo "bundled: plan=$(count PersonalPlan.json) cards=$(count CardsPersonal.json) pdfs=$(count '*.pdf')"
echo "signed app: $KEPT"
echo "install: xcrun devicectl device install app --device ${DEVICE:-<device id>} \"$KEPT\""
