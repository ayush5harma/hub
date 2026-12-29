#!/usr/bin/env bash
# Tests for scripts/public-tree-check.sh and scripts/export_public.sh, in scratch directories only.
# Every name and word here is invented. Run: bash scripts/tests/public_tree_test.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1
CHECK="$ROOT/scripts/public-tree-check.sh"
T="$(mktemp -d)" || exit 1
trap 'rm -rf "$T"' EXIT
passed=0
failed=0

# expect <exit status> <pattern in the output, or ""> <label> <command...>
expect() {
  local want="$1" pattern="$2" label="$3" out status
  shift 3
  out="$("$@" 2>&1)"
  status=$?
  if [ "$status" -eq "$want" ] && { [ -z "$pattern" ] || printf '%s' "$out" | grep -q -- "$pattern"; }; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "FAIL $label: exit $status (wanted $want, pattern '$pattern')"
    printf '%s\n' "$out" | sed 's/^/     /'
  fi
}

put() {   # put <tree> <path> <content>
  mkdir -p "$(dirname "$1/$2")" && printf '%s\n' "$3" > "$1/$2"
}

manifest() {   # manifest <profile dir> <json>
  mkdir -p "$1" && printf '%s\n' "$2" > "$1/public-tree.json"
}

fresh() {   # fresh <name>: a clean scratch tree
  local tree="$T/$1"
  rm -rf "$tree"
  put "$tree" README.md "A sample app. Set DEVELOPMENT_TEAM = YOURTEAMID and use YOURTEAMID.com.example.shared."
  put "$tree" Sources/App.swift 'let group = "ABCDE12345.com.example.app"  // placeholder'
  printf '%s' "$tree"
}

P="$T/profile"
manifest "$P" '{"private": ["Private/", "notes.md"], "words": ["Zarquon", "Wexcombe"]}'
# Built from pieces so that this file holds none of the things it plants.
USERS="/Users"
TEAM="Q7WXK2M9PD"

tree="$(fresh clean)"
expect 0 "clean" "a clean tree passes the structural check" "$CHECK" --tree "$tree" --expect-zero
expect 0 "structure only" "and says no words were checked" "$CHECK" --tree "$tree"
expect 0 "structure and words" "a clean tree passes with words" "$CHECK" --root "$P" --tree "$tree" --expect-zero

tree="$(fresh word)"
put "$tree" docs/a.md "Built by ZARQUON for himself."
expect 1 "MENTION.*docs/a.md" "a planted word fails" "$CHECK" --root "$P" --tree "$tree" --expect-zero
expect 0 "" "the structural check alone does not know words" "$CHECK" --tree "$tree"
expect 0 "1	docs/a.md" "--list prints the count and the path" "$CHECK" --root "$P" --tree "$tree" --list

tree="$(fresh pdf)"
put "$tree" docs/paper.pdf "not really a PDF"
expect 1 "PDF.*docs/paper.pdf" "a planted PDF fails" "$CHECK" --tree "$tree"
tree="$(fresh hidden-pdf)"
put "$tree" docs/paper.txt "%PDF-1.7 renamed"
expect 1 "PDF.*docs/paper.txt" "a renamed PDF fails by its first bytes" "$CHECK" --tree "$tree"
tree="$(fresh sample-pdf)"
put "$tree" "template/profile/documents/Sample letter.pdf" "%PDF-1.4 invented"
expect 0 "clean" "a small fictional sample PDF in template/ passes" "$CHECK" --tree "$tree"
head -c 8000 /dev/zero >> "$tree/template/profile/documents/Sample letter.pdf"
expect 1 "PDF" "a large one does not" "$CHECK" --tree "$tree"
tree="$(fresh sample-resume)"
put "$tree" "template/profile/resume/resume.pdf" "%PDF-1.4 invented"
put "$tree" "App/Resources/DemoResume.pdf" "%PDF-1.4 invented"
expect 0 "clean" "the template resume and the demo resume pass" "$CHECK" --tree "$tree"
tree="$(fresh other-resume)"
put "$tree" "App/Resources/resume.pdf" "%PDF-1.4"
expect 1 "PDF.*App/Resources/resume.pdf" "a resume elsewhere fails" "$CHECK" --tree "$tree"
tree="$(fresh template-pdf)"
put "$tree" "template/profile/documents/Deed.pdf" "%PDF-1.4"
expect 1 "PDF.*Deed.pdf" "another PDF in template/ fails" "$CHECK" --tree "$tree"

for case in \
  "SEED:App/Resources/PersonalPlan.json" \
  "SEED:CardsPersonal.json" \
  "SEED:App/Resources/PersonalResume.tex" \
  "PROFILE:profile.json" \
  "PROFILE:build.json" \
  "PROFILE:Hub.local.json" \
  "PROFILE:config/public-tree.json" \
  "PRIVATE:PersonalDocuments/readme.txt" \
  "PRIVATE:Private/notes.txt" \
  "BACKUP:Hub backup 2027-01-01.hubbackup" \
  "VIDEO:App/Resources/walkthrough.mov" \
  "PROVISION:signing/app.mobileprovision" \
  "KEY:signing/dist.p12"
do
  kind="${case%%:*}"
  path="${case#*:}"
  tree="$(fresh name)"
  put "$tree" "$path" "{}"
  expect 1 "$kind" "$path fails" "$CHECK" --tree "$tree"
done

for path in .claude/settings.json .claude/settings.local.json .claude/memory/note.md .claude/skills \
  .claude/worktrees/x/a.txt sub/.claude/skills/x/SKILL.md template/.claude/settings.json .Claude/notes.md
do
  tree="$(fresh agent)"
  put "$tree" "$path" "{}"
  expect 1 "AGENT" "$path fails" "$CHECK" --tree "$tree"
done
tree="$(fresh skill)"
put "$tree" .claude/skills/x/SKILL.md "A skill."
put "$tree" .claude/skills/x/reference/more.md "More."
expect 0 "clean" "the repository's own skills pass" "$CHECK" --tree "$tree"

# The same in a checkout, where only tracked files count: a forced add is what the ignore rule cannot stop.
agent="$(fresh agent-repo)"
mkdir -p "$agent/scripts" && cp "$CHECK" "$agent/scripts/" && cp "$ROOT/.gitignore" "$agent/"
put "$agent" .claude/skills/x/SKILL.md "A skill."
put "$agent" .claude/settings.json "{}"
git -C "$agent" init -q && git -C "$agent" add -A
expect 0 "clean" "local agent state is ignored and the skills are added" "$agent/scripts/public-tree-check.sh"
expect 0 "" "the skill is tracked" git -C "$agent" ls-files --error-unmatch .claude/skills/x/SKILL.md
git -C "$agent" add -f .claude/settings.json
expect 1 "AGENT.*.claude/settings.json" "a forced add of it fails" "$agent/scripts/public-tree-check.sh"

tree="$(fresh template)"
put "$tree" template/profile/plan/PersonalPlan.json "{}"
put "$tree" template/profile/cards/CardsPersonal.json "{}"
put "$tree" template/profile/build.json "{\"team\": \"$TEAM\"}"
put "$tree" template/profile/profile.json "{}"
put "$tree" App/Resources/DemoWalkthrough.mp4 "clip"
expect 0 "clean" "the template profile and the demo clip pass" "$CHECK" --tree "$tree"
put "$tree" template/profile/notes.md "see $USERS/someone/x"
expect 1 "USER-PATH" "a user path fails in template/ too" "$CHECK" --tree "$tree"

for case in \
  "DEVELOPMENT_TEAM = $TEAM;" \
  "DEVELOPMENT_TEAM[sdk=iphoneos*] = \"$TEAM\";" \
  "\"HUB_SHARED_KEYCHAIN_ACCESS_GROUP\": \"$TEAM.com.example.Shared\"," \
  "<key>teamID</key><string>$TEAM</string>" \
  "CODE_SIGN_IDENTITY = \"Apple Development: A Person ($TEAM)\";" \
  "\"team\": \"$TEAM\""
do
  tree="$(fresh team)"
  put "$tree" project.pbxproj "$case"
  expect 1 "TEAM-ID.*project.pbxproj" "team id in: $case" "$CHECK" --tree "$tree"
done

# Token and mail shapes, put together here so this file holds neither.
for case in "TOKEN ghp_$(printf 'a%.0s' $(seq 36))" "TOKEN AKIA$(printf 'Q%.0s' $(seq 16))" \
  "TOKEN sk-ant-$(printf 'b%.0s' $(seq 40))" "EMAIL invented.person$(printf '@')gmail.com"
do
  tree="$(fresh shape)"
  put "$tree" docs/a.txt "${case#* }"
  expect 1 "${case%% *}.*docs/a.txt" "${case%% *} shape fails" "$CHECK" --tree "$tree"
done

tree="$(fresh zipped)"
printf 'cd %s/someone/work\n' "$USERS" > "$T/inside.txt"
(cd "$T" && python3 -c 'import zipfile,sys; zipfile.ZipFile(sys.argv[1],"w",zipfile.ZIP_DEFLATED).write("inside.txt")' "$tree/fixture.xlsx")
expect 1 "USER-PATH.*fixture.xlsx" "a user path inside a spreadsheet fails" "$CHECK" --tree "$tree"

# A JPEG with an Exif directory, with and without a GPS entry.
jpeg() {   # jpeg <path> <tag, two bytes as \\x escapes>
  mkdir -p "$(dirname "$1")"
  printf "\xff\xd8\xff\xe1\x00\x1cExif\x00\x00II*\x00\x08\x00\x00\x00\x01\x00$2\x04\x00\x01\x00\x00\x00\x00\x00\x00\x00\xff\xd9" > "$1"
}
tree="$(fresh picture)"
jpeg "$tree/shot.jpg" '\x0f\x01'
expect 0 "clean" "a picture without a place passes" "$CHECK" --tree "$tree"
jpeg "$tree/shot.jpg" '\x25\x88'
expect 1 "GPS.*shot.jpg" "a picture that says where it was taken fails" "$CHECK" --tree "$tree"

tree="$(fresh userpath)"
put "$tree" scripts/x.sh "cd $USERS/someone/work"
expect 1 "USER-PATH.*scripts/x.sh" "an absolute user path fails" "$CHECK" --tree "$tree"
tree="$(fresh key)"
put "$tree" a.txt "-----BEGIN RSA PRIVATE ""KEY-----"
expect 1 "KEY.*a.txt" "a private key in any file fails" "$CHECK" --tree "$tree"

tree="$(fresh name-word)"
put "$tree" docs/wexcombe-notes.md "nothing"
expect 1 "MENTION.*wexcombe-notes" "a word in a file name fails" "$CHECK" --root "$P" --tree "$tree"
tree="$(fresh zip)"
python3 -I - "$tree/fixture.xlsx" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("xl/sharedStrings.xml", "<t>Account holder: Zarquon</t>")
PY
expect 1 "MENTION.*fixture.xlsx" "a word inside a spreadsheet fails" "$CHECK" --root "$P" --tree "$tree"
tree="$(fresh continued)"
printf 'name="Zar\\\nquon"\n' > "$tree/a.sh"
expect 1 "MENTION.*a.sh" "a word split by a line continuation fails" "$CHECK" --root "$P" --tree "$tree"
tree="$(fresh utf16)"
python3 -I -c 'import sys; open(sys.argv[1], "wb").write("Zarquon".encode("utf-16"))' "$tree/a.txt"
expect 1 "MENTION.*a.txt" "a word in UTF-16 text fails" "$CHECK" --root "$P" --tree "$tree"
tree="$(fresh link)"
ln -s "/tmp/zarquon/file" "$tree/link"
expect 1 "MENTION.*link" "a symlink is read as its target" "$CHECK" --root "$P" --tree "$tree"

tree="$(fresh private)"
put "$tree" notes.md "mine"
expect 1 "PRIVATE.*notes.md" "a private path in a tree to be published fails" "$CHECK" --root "$P" --tree "$tree"

A="$T/allowed-profile"
manifest "$A" '{"private": [], "words": ["Zarquon"], "allowed": ["zarquon-labs", "io.github.zarquon.hub"],
                "expected": {"LICENSE": 1}}'
tree="$(fresh allowed)"
put "$tree" LICENSE "Copyright (c) Zarquon"
put "$tree" b.txt "github.com/zarquon-labs and io.github.zarquon.hub"
expect 0 "clean" "allowed names and a declared mention pass" "$CHECK" --root "$A" --tree "$tree"
put "$tree" c.txt "zarquon-labs belongs to Zarquon"
expect 1 "MENTION.*c.txt (1)" "the word outside an allowed name still counts" "$CHECK" --root "$A" --tree "$tree"
rm "$tree/c.txt"
put "$tree" LICENSE "Copyright (c) Zarquon Zarquon"
expect 1 "MENTION.*LICENSE (2)" "more mentions than declared fail" "$CHECK" --root "$A" --tree "$tree"
put "$tree" LICENSE "Copyright (c) nobody"
expect 3 "expected" "a stale declaration stops the check" "$CHECK" --root "$A" --tree "$tree"

tree="$(fresh broken)"
for bad in \
  '{"private": [], "words": []}' \
  '{"private": [], "words": ["abc"]}' \
  '{"private": "x", "words": ["Zarquon"]}' \
  '{"private": [], "words": ["Zarquon"], "allowed": ["Zarquon"]}' \
  '{"private": [], "words": ["Zarquon"], "allowed": ["mail.zarquon.com"]}' \
  'not json'
do
  manifest "$T/bad" "$bad"
  expect 3 "public-tree-check" "refuses the manifest $bad" "$CHECK" --root "$T/bad" --tree "$tree"
done
expect 3 "no " "refuses a profile with no public-tree.json" "$CHECK" --root "$T" --tree "$tree"
expect 3 "needs a value" "a flag without its value" "$CHECK" --tree
mkdir -p "$T/empty"
expect 3 "empty" "an empty tree is not a clean one" "$CHECK" --tree "$T/empty"

# ── A checkout: only tracked files, private paths skipped, the manifest itself not counted ──
repo="$T/repo"
mkdir -p "$repo/scripts"
cp "$CHECK" "$repo/scripts/"
put "$repo" README.md "clean"
put "$repo" notes.md "Zarquon"
put "$repo" untracked.txt "Zarquon"
git -C "$repo" init -q --template= && git -C "$repo" add scripts README.md notes.md
expect 0 "clean" "a checkout: untracked and private files are left out" "$repo/scripts/public-tree-check.sh" --root "$P"
git -C "$repo" add untracked.txt
expect 1 "MENTION.*untracked.txt" "once tracked it counts" "$repo/scripts/public-tree-check.sh" --root "$P"

# ── The export ──
export_repo() {   # a scratch source repository with the export script, an allowlist and one private file
  local src="$T/src"
  rm -rf "$src" "$T/out"
  mkdir -p "$src/scripts"
  cp "$CHECK" "$ROOT/scripts/export_public.sh" "$src/scripts/"
  put "$src" README.md "A sample app."
  put "$src" App/a.swift "let a = 1"
  put "$src" "App/with space.txt" "x"
  put "$src" notes.md "private notes"
  put "$src" scripts/public-allowlist.txt "# what is published
README.md
App/
scripts/
missing/"
  # A rule that would drop a tracked file from a plain `git add` in the new tree.
  put "$src" .gitignore "*.cfg"
  put "$src" App/kept.cfg "y"
  printf '.gitignore\n' >> "$src/scripts/public-allowlist.txt"
  git -C "$src" init -q --template= && git -C "$src" add -A -f &&
    git -C "$src" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm one
  printf '%s' "$src"
}
run_export() {
  "$1/scripts/export_public.sh" --profile "$P" --out "$T/out" --author "Publisher <publisher@example.com>"
}

src="$(export_repo)"
expect 0 "1 commit" "a clean source exports" run_export "$src"
expect 0 "" "the export has one commit" test "$(git -C "$T/out" rev-list --count HEAD)" = 1
expect 0 "" "by the named author" test "$(git -C "$T/out" log -1 --format='%an <%ae> %cn <%ce>')" = \
  "Publisher <publisher@example.com> Publisher <publisher@example.com>"
expect 0 "" "with no remote" test -z "$(git -C "$T/out" remote)"
expect 0 "" "an ignored but tracked file is in it" git -C "$T/out" ls-files --error-unmatch App/kept.cfg
expect 0 "" "what is not listed is not in it" test ! -e "$T/out/notes.md"
expect 3 "already exists" "it will not write over a directory" run_export "$src"

src="$(export_repo)"
put "$src" App/a.swift "// Zarquon's flat"
git -C "$src" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qam two
expect 1 "MENTION.*App/a.swift" "a planted word refuses the export" run_export "$src"
expect 0 "" "and leaves nothing behind" test ! -e "$T/out"
src="$(export_repo)"
put "$src" App/paper.pdf "%PDF-1.7"
git -C "$src" add -f App/paper.pdf &&
  git -C "$src" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm two
expect 1 "PDF.*App/paper.pdf" "a planted PDF refuses the export" run_export "$src"
expect 0 "" "and leaves nothing behind" test -z "$(find "$T" -maxdepth 1 -name 'out*')"
src="$(export_repo)"
put "$src" App/a.swift "let a = 2"
expect 3 "uncommitted" "uncommitted changes refuse the export" run_export "$src"
src="$(export_repo)"
expect 3 "author" "the author must be named" "$src/scripts/export_public.sh" --profile "$P" --out "$T/out"

# Exporting with the shipped invented profile: its word file is copied into the export.
rm -rf "$T/out"
src="$(export_repo)"
put "$src" template/profile/public-tree.json '{"private": [], "words": ["zarquon"]}'
printf 'template/\n' >> "$src/scripts/public-allowlist.txt"
git -C "$src" add -A -f &&
  git -C "$src" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm two
expect 0 "1 commit" "the invented word file does not count itself" \
  "$src/scripts/export_public.sh" --profile "$src/template/profile" --out "$T/out" --author "P <p@example.com>"
rm -rf "$T/out"
expect 1 "MENTION.*template/profile/public-tree.json" "but is counted against another word file" run_export "$src"

echo "public_tree_test: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
