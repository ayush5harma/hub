#!/bin/bash
# Records every screenshot tour (UI test classes deriving from ScreenshotTourCase) in light, dark
# and Accessibility XL on one simulator, then writes index.html: a contact sheet of the run, side
# by side with a previous run when --compare is given.
#
#   scripts/screenshot_tour.sh --udid <simulator UDID> --out <run folder> [--compare <previous run folder>]
#                              [--modes light,dark,axxl] [--only <TestClass[/testMethod]>] [--skip-build] [--sheet-only]
#
# The tours use the bundled example seed and the fictional -HubDemoRich seed only; the project is
# generated without --personal so no personal bundle can reach a screenshot. The status bar is
# pinned to 9:41 and tours scroll without fling, so an unchanged screen yields the same pixels;
# the sheet marks "same" / "changed" by pixels (Pillow) or, without Pillow, by bytes. Test failures are reported, not fatal: a tour that
# cannot reach a screen at Accessibility XL is itself a finding.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UDID="" OUT="" COMPARE="" MODES="light,dark,axxl" ONLY="" SKIP_BUILD=0 SHEET_ONLY=0
DERIVED="${HUB_TOUR_DERIVED_DATA:-/tmp/hub-tour-dd}"

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --udid) UDID="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --compare) COMPARE="$2"; shift 2 ;;
    --modes) MODES="$2"; shift 2 ;;
    --only) ONLY="$2"; shift 2 ;;
    --derived-data) DERIVED="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --sheet-only) SHEET_ONLY=1; shift ;;
    -h|--help) usage ;;
    *) echo "Unknown argument: $1" >&2; usage ;;
  esac
done
[ -n "$OUT" ] || usage
[ -z "$COMPARE" ] || [ -d "$COMPARE" ] || { echo "No previous run at $COMPARE" >&2; exit 2; }
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
[ -z "$COMPARE" ] || COMPARE="$(cd "$COMPARE" && pwd)"

if [ "$SHEET_ONLY" -eq 0 ]; then
  [ -n "$UDID" ] || usage
  xcrun simctl bootstatus "$UDID" -b >/dev/null || { echo "Simulator $UDID did not boot" >&2; exit 1; }

  if [ -n "$ONLY" ]; then
    TESTS=("-only-testing:HubUITests/$ONLY")
  else
    TESTS=()
    for class in $(grep -ho 'class [A-Za-z0-9_]*: ScreenshotTourCase' "$ROOT"/HubUITests/*.swift | awk '{print $2}' | tr -d ':' | sort); do
      TESTS+=("-only-testing:HubUITests/$class")
    done
  fi
  [ ${#TESTS[@]} -gt 0 ] || { echo "No tour classes found" >&2; exit 1; }

  XCB=(xcodebuild -project "$ROOT/Hub.xcodeproj" -scheme Hub
       -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO)
  if [ "$SKIP_BUILD" -eq 0 ]; then
    python3 "$ROOT/scripts/generate_project.py" >/dev/null || exit 1
    echo "Building for testing ($DERIVED)"
    "${XCB[@]}" build-for-testing >"$OUT/build.log" 2>&1 || { echo "Build failed, see $OUT/build.log" >&2; exit 1; }
  fi

  xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 >/dev/null 2>&1
  restore() {
    xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1
    xcrun simctl status_bar "$UDID" clear >/dev/null 2>&1
  }
  trap restore EXIT

  : >"$OUT/summary.txt"
  IFS=',' read -r -a MODE_LIST <<<"$MODES"
  for mode in "${MODE_LIST[@]}"; do
    case "$mode" in
      light) appearance=light; size="" ;;
      dark) appearance=dark; size="" ;;
      axxl) appearance=light; size="UICTContentSizeCategoryAccessibilityXL" ;;
      *) echo "Unknown mode $mode (light, dark, axxl)" >&2; exit 2 ;;
    esac
    rm -rf "${OUT:?}/$mode"
    mkdir -p "$OUT/$mode"
    xcrun simctl ui "$UDID" appearance "$appearance" >/dev/null
    echo "Recording $mode"
    TEST_RUNNER_HUB_SCREENSHOT_DIR="$OUT/$mode" TEST_RUNNER_HUB_CONTENT_SIZE="$size" \
      "${XCB[@]}" test-without-building "${TESTS[@]}" >"$OUT/$mode.log" 2>&1
    status=$?
    count=$(find "$OUT/$mode" -maxdepth 1 -name '*.png' | wc -l | tr -d ' ')
    failures=$(grep -cE "^Test Case .* failed" "$OUT/$mode.log")
    line="$mode: $count screenshots, xcodebuild exit $status, $failures failed test case(s)"
    echo "$line" | tee -a "$OUT/summary.txt"
    grep -E "error: -\[|^Test Case .* failed" "$OUT/$mode.log" | sed 's/^/  /' | tee -a "$OUT/summary.txt"
  done
fi

python3 - "$OUT" "$COMPARE" <<'PY'
import hashlib, html, os, sys
out, previous = sys.argv[1], sys.argv[2] or None
modes = [m for m in ("light", "dark", "axxl") if os.path.isdir(os.path.join(out, m))]

try:
    from PIL import Image, ImageChops
except ImportError:
    Image = None

def digest(path):
    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()

def compare(before, now):
    """("same" | "changed", share of pixels that differ or None). Pixel-based when Pillow is
    installed, ignoring the home indicator, whose tint follows what is behind it and differed
    between two runs of an unchanged UI; byte-based otherwise."""
    if digest(before) == digest(now):
        return "same", 0.0
    if Image is None:
        return "changed", None
    a, b = Image.open(before).convert("RGB"), Image.open(now).convert("RGB")
    if a.size != b.size:
        return "changed", 1.0
    width, height = a.size
    box = (0, 0, width, int(height * 0.983))
    mask = ImageChops.difference(a.crop(box), b.crop(box)).convert("L").point(lambda v: 255 if v > 24 else 0)
    share = mask.histogram()[255] / (box[2] * box[3])
    return ("same" if share < 0.0005 else "changed"), share

def shots(folder):
    return {f[:-4] for f in os.listdir(folder) if f.endswith(".png")} if os.path.isdir(folder) else set()

sections, totals = [], {"same": 0, "changed": 0, "new": 0, "removed": 0, "shots": 0}
for mode in modes:
    now_dir = os.path.join(out, mode)
    before_dir = os.path.join(previous, mode) if previous else None
    names = sorted(shots(now_dir) | (shots(before_dir) if before_dir else set()))
    rows = []
    for name in names:
        now = os.path.join(now_dir, name + ".png")
        before = os.path.join(before_dir, name + ".png") if before_dir else None
        has_now, has_before = os.path.exists(now), bool(before) and os.path.exists(before)
        share = None
        if not previous:
            state = ""
        elif has_now and has_before:
            state, share = compare(before, now)
        else:
            state = "new" if has_now else "removed"
        if state:
            totals[state] += 1
        totals["shots"] += has_now
        def cell(path, present):
            if not present:
                return '<td class="missing">none</td>'
            rel = html.escape(os.path.relpath(path, out))
            return f'<td><a href="{rel}"><img loading="lazy" src="{rel}" alt=""></a></td>'
        cells = (cell(before, has_before) if previous else "") + cell(now, has_now)
        tag = state + (f" {share:.1%}" if state == "changed" and share is not None else "")
        rows.append(f'<tr class="{state}"><th>{html.escape(name)}<br><span class="tag">{tag}</span></th>{cells}</tr>')
    header = "<tr><th>Shot</th>" + ("<th>Previous</th>" if previous else "") + "<th>This run</th></tr>"
    sections.append(f"<h2>{mode}</h2><table>{header}{''.join(rows)}</table>")

summary_path = os.path.join(out, "summary.txt")
summary = open(summary_path).read() if os.path.exists(summary_path) else ""
counts = f"{totals['shots']} screenshots"
if previous:
    counts += f" · {totals['changed']} changed · {totals['new']} new · {totals['removed']} removed · {totals['same']} same"
title = os.path.basename(out) + (" vs " + os.path.basename(previous) if previous else "")
page = f"""<!doctype html><meta charset="utf-8"><title>{html.escape(title)}</title>
<style>
body {{ font: 14px -apple-system, sans-serif; margin: 24px; color: #1d1d1f; background: #f5f5f7; }}
table {{ border-collapse: collapse; }} th {{ text-align: left; vertical-align: top; padding: 8px; width: 220px; }}
td {{ padding: 6px; vertical-align: top; }} img {{ width: 260px; border-radius: 12px; border: 1px solid #ccc; }}
.tag {{ font-weight: 600; }} tr.changed .tag {{ color: #b25000; }} tr.new .tag {{ color: #0a6b2d; }} tr.removed .tag {{ color: #b00020; }}
.missing {{ width: 260px; color: #666; }} pre {{ background: #fff; padding: 12px; border-radius: 8px; white-space: pre-wrap; }}
body.only-changed tr.same {{ display: none; }}
</style>
<h1>{html.escape(title)}</h1><p>{counts}</p>
<label><input type="checkbox" onchange="document.body.classList.toggle('only-changed', this.checked)"> Hide unchanged</label>
<pre>{html.escape(summary)}</pre>
{''.join(sections)}
"""
with open(os.path.join(out, "index.html"), "w") as handle:
    handle.write(page)
print("Sheet:", os.path.join(out, "index.html"), "-", counts)
PY
