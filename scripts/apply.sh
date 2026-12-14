#!/usr/bin/env bash
# Copy the jt-forge template (and stacks) into a git repo. Does NOT commit.
#
# Usage: scripts/apply.sh [--stack NAME]... [--owner-name N] [--owner-email E]
#                         [--owner-github G] [--dry-run] [--force] <repo-path>
#   --stack          expo-rn or fastapi. Can repeat.
#   --owner-*        repo owner identity. Default: git config user.name / user.email of the target repo.
#   --dry-run        show what would happen. Change nothing.
#   --force          overwrite files that differ. Default: skip them and show the diff.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
stacks=()
owner_name=""
owner_email=""
owner_github=""
dry=0
force=0
target=""

while [ $# -gt 0 ]; do
  case "$1" in
    --stack) stacks+=("$2"); shift ;;
    --owner-name) owner_name="$2"; shift ;;
    --owner-email) owner_email="$2"; shift ;;
    --owner-github) owner_github="$2"; shift ;;
    --dry-run) dry=1 ;;
    --force) force=1 ;;
    -h | --help)
      sed -n '2,11p' "$0"
      exit 0
      ;;
    -*)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
    *) target="$1" ;;
  esac
  shift
done

[ -n "$target" ] || { echo "Missing <repo-path>. Use --help." >&2; exit 2; }
git -C "$target" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Not a git repo: $target" >&2; exit 1; }
target=$(cd "$target" && pwd)

[ -n "$owner_name" ] || owner_name=$(git -C "$target" config user.name || true)
[ -n "$owner_email" ] || owner_email=$(git -C "$target" config user.email || true)
if [ -z "$owner_github" ] && [[ "$owner_email" =~ ^[0-9]+\+([^@]+)@users\.noreply\.github\.com$ ]]; then
  owner_github="${BASH_REMATCH[1]}"
fi
if [ -z "$owner_email" ]; then
  echo "No owner email. Set git user.email in the target repo, or pass --owner-email." >&2
  exit 1
fi
[ -n "$owner_github" ] || echo "WARNING: no GitHub user name. CODEOWNERS keeps the placeholder @OWNER_GITHUB. Pass --owner-github."

for s in "${stacks[@]}"; do
  [ -d "$root/stacks/$s" ] || { echo "Unknown stack: $s" >&2; exit 2; }
done

# ---- Build the full file set in a staging folder ----
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -a "$root/template/." "$stage/"
[ ! -f "$stage/cursorignore.template" ] || mv "$stage/cursorignore.template" "$stage/.cursorignore"
mkdir -p "$stage/.cursor/hooks"
cp -p "$root"/global/hooks/*.sh "$stage/.cursor/hooks/"
mkdir -p "$stage/scripts/verify.d" "$stage/.cursor/rules"
cp -p "$root/global/bin/trash" "$stage/scripts/trash"
mkdir -p "$stage/.cursor/agents"
cp -p "$root"/global/agents/*.md "$stage/.cursor/agents/"
for s in "${stacks[@]}"; do
  sd="$root/stacks/$s"
  [ ! -d "$sd/rules" ] || cp -p "$sd"/rules/* "$stage/.cursor/rules/"
  [ ! -d "$sd/verify.d" ] || cp -p "$sd"/verify.d/* "$stage/scripts/verify.d/"
  [ ! -d "$sd/files" ] || cp -a "$sd/files/." "$stage/"
  if [ -d "$sd/ci-setup.d" ]; then
    mkdir -p "$stage/scripts/ci-setup.d"
    cp -p "$sd"/ci-setup.d/* "$stage/scripts/ci-setup.d/"
  fi
  [ ! -f "$sd/environment.json" ] || cp -p "$sd/environment.json" "$stage/.cursor/environment.json"
  [ ! -f "$sd/dependabot.snippet.yml" ] || cat "$sd/dependabot.snippet.yml" >>"$stage/.github/dependabot.yml"
  if [ -f "$sd/harness.set" ]; then # KEY=VALUE lines. They set policy keys in harness.env.
    while IFS= read -r line; do
      case "$line" in "" | "#"*) continue ;; esac
      awk -v k="${line%%=*}" -v v="${line#*=}" 'BEGIN{FS=OFS="="} $1==k {print k "=" v; next} {print}' \
        "$stage/.cursor/harness.env" >"$stage/.cursor/harness.env.tmp"
      mv "$stage/.cursor/harness.env.tmp" "$stage/.cursor/harness.env"
    done <"$sd/harness.set"
  fi
done
if [ -n "$owner_github" ]; then
  sed "s/@OWNER_GITHUB/@$owner_github/g" "$stage/.github/CODEOWNERS" >"$stage/.github/CODEOWNERS.tmp"
  mv "$stage/.github/CODEOWNERS.tmp" "$stage/.github/CODEOWNERS"
fi
{
  echo "# Repo owner identity. Used by scripts/check-author.sh and the guard hook."
  echo "OWNER_NAME=\"$owner_name\""
  echo "OWNER_EMAIL=\"$owner_email\""
  echo "OWNER_GITHUB=\"$owner_github\""
} >"$stage/.cursor/owner.env"
cp "$root/VERSION" "$stage/.cursor/.harness-version"
# An empty verify.d folder would not exist in git. Keep the folder when no stack adds a file.
rmdir "$stage/scripts/verify.d" 2>/dev/null || true

# ---- Copy staged files into the target ----
new=0 same=0 skipped=0 over=0
while IFS= read -r rel; do
  s="$stage/$rel"
  d="$target/$rel"
  if [ ! -e "$d" ]; then
    echo "add       $rel"
    new=$((new + 1))
    if [ "$dry" -eq 0 ]; then
      mkdir -p "$(dirname "$d")"
      cp -p "$s" "$d"
    fi
  elif cmp -s "$s" "$d"; then
    same=$((same + 1))
  elif [ "$force" -eq 1 ]; then
    echo "overwrite $rel"
    over=$((over + 1))
    if [ "$dry" -eq 0 ]; then cp -p "$s" "$d"; fi
  else
    echo "SKIP      $rel (differs). Diff (repo vs jt-forge):"
    diff -u "$d" "$s" | head -n 30 | sed 's/^/          /' || true
    skipped=$((skipped + 1))
  fi
done < <(cd "$stage" && find . -type f | sed 's|^\./||' | sort)

echo ""
echo "Done: $new added, $over overwritten, $same already the same, $skipped skipped. (dry-run=$dry)"
branch=$(git -C "$target" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
case "$branch" in
  main | master) echo "NOTE: the repo is on '$branch'. Create a branch before you commit: git switch -c chore/jt-forge" ;;
  *) ;;
esac
echo "Nothing was committed. Review with: git -C '$target' status"
