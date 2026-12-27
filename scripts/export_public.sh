#!/usr/bin/env bash
# export_public: a fresh repository with one commit, holding only what may be published.
#
#   scripts/export_public.sh --profile DIR --out NEWDIR --author "Name <email>" [--message TEXT]
#
# WHY. The history of the private repository holds the owner's papers, so the public one cannot be a clone
# of it: it starts from the files listed in scripts/public-allowlist.txt, as they are in HEAD, in a new
# repository with no past. Both checks of scripts/public-tree-check.sh run on that tree first, with the
# words from DIR/public-tree.json, and any hit leaves nothing behind.
#
# It never pushes and adds no remote. Push from NEWDIR yourself after looking at it.
#
# The author is required and is written as both author and committer: the commit must not pick up
# whatever name and address this Mac's git happens to carry.
#
# Exit status: 0 exported; 1 a check found something; 3 wrong usage or a tree it cannot export.
set -u

die() { echo "export_public: $*" >&2; exit 3; }
usage() { sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//' >&2; }

PROFILE="" OUT="" AUTHOR="" MESSAGE="Hub: first public release"
while [ $# -gt 0 ]; do
  case "$1" in
    --profile|--out|--author|--message)
      [ $# -ge 2 ] && [ "${2#--}" = "$2" ] || { usage; die "$1 needs a value"; }
      case "$1" in
        --profile) PROFILE="$2" ;;
        --out)     OUT="$2" ;;
        --author)  AUTHOR="$2" ;;
        --message) MESSAGE="$2" ;;
      esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown argument '$1'" ;;
  esac
done
[ -n "$PROFILE" ] || { usage; die "--profile is needed: the word check reads its public-tree.json"; }
[ -n "$OUT" ] || { usage; die "--out is needed"; }
name="${AUTHOR% <*}"
email="${AUTHOR##* <}"; email="${email%>}"
case "$AUTHOR" in
  ?*" <"?*@?*">") ;;
  *) usage; die "--author is needed, as \"Name <email>\"" ;;
esac

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 3
ROOT="$(git -C "$SRC" rev-parse --show-toplevel 2>/dev/null)" || die "$SRC is not a git repository"
[ "$ROOT" = "$SRC" ] || die "$SRC is not the top of its repository"
# The export is made from HEAD, so a change that is not committed would be silently missing from it, and
# the check and the allowlist run from the working tree.
[ -z "$(git -C "$SRC" status --porcelain --untracked-files=no)" ] \
  || die "there are uncommitted changes; commit them first (the export is made from HEAD)"

[ -e "$OUT" ] && die "$OUT already exists; name a directory that does not"
parent="$(dirname "$OUT")"
[ -d "$parent" ] || die "$parent is not a directory"
OUT="$(cd "$parent" && pwd -P)/$(basename "$OUT")"
case "$OUT/" in "$SRC"/*) die "--out must be outside the repository" ;; esac

WORK="$(mktemp -d "$OUT.XXXXXX")" || die "cannot make a directory beside $OUT"
LISTS="$(mktemp -d)" || die "cannot make a temporary directory"
trap 'rm -rf "$WORK" "$LISTS"' EXIT

# ── What is published ────────────────────────────────────────────────────────
git -C "$SRC" show HEAD:scripts/public-allowlist.txt > "$LISTS/allow" 2>/dev/null \
  || die "HEAD has no scripts/public-allowlist.txt"
: > "$LISTS/picked"
: > "$LISTS/excluded"
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  target="$LISTS/picked"
  case "$line" in '!'*) line="${line#!}"; target="$LISTS/excluded" ;; esac
  git -C "$SRC" -c core.quotePath=false ls-tree -r --name-only HEAD -- "$line" > "$LISTS/one" \
    || die "git cannot list $line"
  [ -s "$LISTS/one" ] || echo "note: nothing tracked matches '$line'"
  cat "$LISTS/one" >> "$target"
done < "$LISTS/allow"
sort -u "$LISTS/excluded" > "$LISTS/excluded.sorted"
sort -u "$LISTS/picked" | comm -23 - "$LISTS/excluded.sorted" > "$LISTS/files"
[ -s "$LISTS/files" ] || die "the allowlist picks no file"
git -C "$SRC" -c core.quotePath=false ls-tree -r --name-only HEAD | sort > "$LISTS/all"
comm -23 "$LISTS/all" "$LISTS/files" > "$LISTS/left"

files=()
while IFS= read -r f; do files+=(":(literal)$f"); done < "$LISTS/files"
git -C "$SRC" archive --format=tar HEAD -- "${files[@]}" > "$LISTS/tree.tar" || die "git archive failed"
tar -xf "$LISTS/tree.tar" -C "$WORK" || die "cannot unpack the tree"

# ── The checks, before anything is committed ────────────────────────────────
"$SRC/scripts/public-tree-check.sh" --root "$PROFILE" --tree "$WORK" --expect-zero
status=$?
if [ "$status" -ne 0 ]; then
  echo "export_public: refused; nothing was written" >&2
  exit "$status"
fi

# ── One commit ──────────────────────────────────────────────────────────────
# No template, hooks or signing from this Mac's git configuration, and -f so that neither the tree's own
# .gitignore nor a global one drops a listed file.
g() {
  git -C "$WORK" -c core.hooksPath=/dev/null -c commit.gpgsign=false -c core.autocrlf=false \
    -c user.name="$name" -c user.email="$email" "$@"
}
git init -q --template= "$WORK" || die "git init failed"
g symbolic-ref HEAD refs/heads/main || die "cannot name the branch"
g add -f -A || die "git add failed"
GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$email" GIT_COMMITTER_NAME="$name" GIT_COMMITTER_EMAIL="$email" \
  TZ=UTC g commit -q -m "$MESSAGE" || die "git commit failed"

want=$(wc -l < "$LISTS/files" | tr -d ' ')
have=$(g ls-files | wc -l | tr -d ' ')
[ "$want" = "$have" ] || die "$want files were listed and $have committed"
[ "$(g rev-list --count HEAD)" = 1 ] || die "the export does not have exactly one commit"
chmod 755 "$WORK"
mv "$WORK" "$OUT" || die "cannot move the export to $OUT"

left=$(wc -l < "$LISTS/left" | tr -d ' ')
if [ "$left" -gt 0 ]; then
  echo "left out, not on the allowlist ($left):"
  sed 's/^/  /' "$LISTS/left"
fi
echo "exported $have files in 1 commit to $OUT; nothing was pushed"
