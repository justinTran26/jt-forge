#!/usr/bin/env bash
# Add jt-forge to a git repo, or update it there. Never commits. Never deletes a file.
#
# Usage: scripts/apply.sh [--agent NAME]... [--stack NAME]... [--with-skills] [--owner-name N]
#                         [--owner-email E] [--owner-github G] [--dry-run] [--update] <repo-path>
#   --agent        claude, antigravity, gemini (legacy), grok, or all. Can repeat.
#                  Default: the agents in .harness/lock, else claude, antigravity, and grok.
#   --stack        a folder name in stacks/. Can repeat. Default: the stacks in .harness/lock.
#   --with-skills  copy the skills into the repo too. Default: the choice in .harness/lock, else no.
#   --owner-*      repo owner identity. Default: owner.env of the repo, else its git user.name and user.email.
#   --dry-run      show what would happen. Change nothing.
#   --update       replace managed files that differ. Default: skip them and show the diff.
#                  Files that the repo owns (AGENTS.md, .github, policy) are never replaced.
#   --force        the 0.5 name of --update.
# Exit: 0 done, 1 a problem (for example a settings file to merge by hand), 2 wrong usage.
set -euo pipefail

HARNESS_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/stage.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/stage.sh"
# shellcheck source=lib/merge.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/merge.sh"

agents="" stacks="" skills="" target=""
owner_name="" owner_email="" owner_github="" owner_flag=0
dry=0 update=0

usage_error() { echo "$* Use --help." >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --agent | --stack | --owner-name | --owner-email | --owner-github)
      [ $# -ge 2 ] && [ -n "$2" ] || usage_error "$1 needs a value."
      case "$1" in
        --agent)
          case "$2" in
            all) agents="$KNOWN_AGENTS" ;;
            *)
              render_known_agent "$2" 2>/dev/null || usage_error "Unknown agent: $2."
              agents="$agents $2"
              ;;
          esac
          ;;
        --stack)
          [[ "$2" =~ ^[A-Za-z0-9_-]+$ ]] && [ -d "$HARNESS_ROOT/stacks/$2" ] || usage_error "Unknown stack: $2."
          stacks="$stacks $2"
          ;;
        --owner-name) owner_name="$2" owner_flag=1 ;;
        --owner-email) owner_email="$2" owner_flag=1 ;;
        --owner-github) owner_github="$2" owner_flag=1 ;;
      esac
      shift
      ;;
    --with-skills) skills=1 ;;
    --dry-run) dry=1 ;;
    --update) update=1 ;;
    --force)
      update=1
      echo "NOTE: --force now means --update. It does not replace files that the repo owns."
      ;;
    -h | --help)
      sed -n '2,17p' "$0"
      exit 0
      ;;
    -*) usage_error "Unknown option: $1." ;;
    *)
      [ -z "$target" ] || usage_error "Give one <repo-path>."
      target="$1"
      ;;
  esac
  shift
done

[ -n "$target" ] || usage_error "Missing <repo-path>."
command -v jq >/dev/null || { echo "jq is not installed. Install it first." >&2; exit 1; }
prefix=$(git -C "$target" rev-parse --show-prefix 2>/dev/null) || { echo "Not a git repo: $target" >&2; exit 1; }
[ -z "$prefix" ] || { echo "Not the top folder of the repo: $target" >&2; exit 1; }
target=$(cd "$target" && pwd)

# env_val <file> <KEY>: read KEY=value as data. The file is never executed.
env_val() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" | tail -n 1 | sed -e "s/^[\"']//" -e "s/[\"']\$//"
}

# ---- Defaults: the lock, then the owner file of the repo, then git ----
lock="$target/.harness/lock"
locked_agents=$(env_val "$lock" AGENTS)
locked_stacks=$(env_val "$lock" STACKS)
[[ "$locked_agents$locked_stacks" =~ ^[A-Za-z0-9_\ -]*$ ]] || { echo ".harness/lock is damaged. Repair or remove it." >&2; exit 1; }
[ -n "$agents" ] || agents="${locked_agents:-$CURRENT_AGENTS}"
[ -n "$stacks" ] || stacks="$locked_stacks"
[ -n "$skills" ] || skills=$(env_val "$lock" SKILLS)

owner_file="$target/.harness/owner.env"
[ -f "$owner_file" ] || owner_file="$target/.cursor/owner.env"
[ -n "$owner_name" ] || owner_name=$(env_val "$owner_file" OWNER_NAME)
[ -n "$owner_name" ] || owner_name=$(git -C "$target" config user.name || true)
[ -n "$owner_email" ] || owner_email=$(env_val "$owner_file" OWNER_EMAIL)
[ -n "$owner_email" ] || owner_email=$(git -C "$target" config user.email || true)
[ -n "$owner_github" ] || owner_github=$(env_val "$owner_file" OWNER_GITHUB)
if [ -z "$owner_github" ] && [[ "$owner_email" =~ ^[0-9]+\+([^@]+)@users\.noreply\.github\.com$ ]]; then
  owner_github="${BASH_REMATCH[1]}"
fi
if [ -z "$owner_email" ]; then
  echo "No owner email. Set git user.email in the target repo, or pass --owner-email." >&2
  exit 1
fi
[[ "$owner_github" =~ ^[A-Za-z0-9_/-]*$ ]] || { echo "Not a GitHub name: $owner_github" >&2; exit 1; }
[ -n "$owner_github" ] || echo "WARNING: no GitHub user name. CODEOWNERS keeps the placeholder @OWNER_GITHUB. Pass --owner-github."

# ---- Build the full file set in a staging folder ----
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
# shellcheck disable=SC2034 # read by stage_repo
STAGE_AGENTS="$agents" STAGE_STACKS="$stacks" STAGE_SKILLS="${skills:-0}" \
  OWNER_NAME="$owner_name" OWNER_EMAIL="$owner_email" OWNER_GITHUB="$owner_github"
stage_repo "$work" || exit 1

# migrate_env <name>: a 0.5 repo keeps its values. Start from .cursor/<name>, then add the keys that are new.
migrate_env() {
  local old="$target/.cursor/$1" new="$work/tree/.harness/$1"
  [ ! -e "$target/.harness/$1" ] && [ -f "$old" ] || return 0
  awk '
    function key() { return substr($0, 1, index($0, "=") - 1) }
    FILENAME == ARGV[1] { print; if (/^[A-Za-z_][A-Za-z0-9_]*=/) have[key()] = 1; next }
    /^#/ { notes = notes $0 "\n"; next }
    /^[A-Za-z_][A-Za-z0-9_]*=/ { if (!(key() in have)) printf "%s%s\n", notes, $0 }
    { notes = "" }
  ' "$old" "$new" >"$work/env"
  cat "$work/env" >"$new"
  echo "migrate   .harness/$1 (values from .cursor/$1)"
}
migrate_env harness.env
[ "$owner_flag" -eq 1 ] || [ -z "$(env_val "$target/.cursor/owner.env" OWNER_EMAIL)" ] || migrate_env owner.env

# ---- Copy or merge the staged files into the target ----
added=0 updated=0 merged=0 same=0 skipped=0 problems=0
problem() { echo "PROBLEM   $1"; problems=$((problems + 1)); }
add() {
  echo "add       $rel"
  added=$((added + 1))
  [ "$dry" -eq 1 ] || { mkdir -p "$(dirname "$dst")" && cp -p "$src" "$dst"; }
}
replace() {
  echo "update    $rel"
  updated=$((updated + 1))
  [ "$dry" -eq 1 ] || cp -p "$src" "$dst"
}
skip() { # skip <reason>
  echo "SKIP      $rel ($1). Diff (repo vs jt-forge):"
  diff -u "$dst" "$src" | tail -n +3 | head -n 30 | sed 's/^/          /' || true
  skipped=$((skipped + 1))
}
# is_same: the content is equal, and a script is executable.
is_same() { cmp -s "$src" "$dst" && { [ ! -x "$src" ] || [ -x "$dst" ]; }; }

merge_json() { # merge_json <kind>
  if ! merge_settings "$1" "$dst" "$src" >"$work/merged"; then
    problem "$rel: not changed. The hooks do not run until you add this by hand:"
    sed 's/^/          /' "$src"
  elif jq -e -n --slurpfile a "$dst" --slurpfile b "$work/merged" '$a == $b' >/dev/null; then
    same=$((same + 1))
  else
    echo "merge     $rel"
    merged=$((merged + 1))
    [ "$dry" -eq 1 ] || cat "$work/merged" >"$dst"
  fi
}
set_block() {
  : >"$work/block"
  [ ! -f "$dst" ] || cat "$dst" >"$work/block"
  if ! block_set "$work/block" "$src"; then
    problem "$rel: not changed."
  elif [ -f "$dst" ] && cmp -s "$work/block" "$dst"; then
    same=$((same + 1))
  else
    echo "merge     $rel"
    merged=$((merged + 1))
    [ "$dry" -eq 1 ] || { mkdir -p "$(dirname "$dst")" && cat "$work/block" >"$dst"; }
  fi
}

while IFS=$'\t' read -r class rel extra; do
  src="$work/tree/$rel"
  dst="$target/$rel"
  if [ "$class" = block ]; then
    set_block
  elif [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
    add
  elif [ ! -f "$dst" ]; then
    problem "$rel: not a regular file. Not changed."
  elif [ "$class" = json ]; then
    merge_json "$extra"
  elif is_same; then
    same=$((same + 1))
  else
    case "$class" in
      lock) replace ;;
      managed)
        if [ "$update" -eq 0 ]; then
          skip "differs. Use --update to replace it"
        elif [ "$rel" = GEMINI.md ] && ! grep -q 'Generated by jt-forge' "$dst"; then
          skip "it is your own file. Move its text to AGENTS.md, remove it, and run this again"
        else
          replace
        fi
        ;;
      keep) same=$((same + 1)) ;;
      *) skip "the repo owns it" ;;
    esac
  fi
done <"$work/manifest"

echo ""
echo "Done: $added added, $updated updated, $merged merged, $same already the same, $skipped skipped, $problems problem(s). (dry-run=$dry)"

# ---- Notes ----
for a in $locked_agents; do
  case " $agents " in *" $a "*) ;; *) echo "NOTE: $a is no longer in .harness/lock. Its files stay. To keep it, also pass --agent $a." ;; esac
done
for s in $locked_stacks; do
  case " $stacks " in *" $s "*) ;; *) echo "NOTE: the stack $s is no longer in .harness/lock. Its files stay. To keep it, also pass --stack $s." ;; esac
done
if [ ! -f "$lock" ] || [ "$dry" -eq 1 ]; then
  [ -n "$stacks" ] || [ ! -f "$target/.cursor/.harness-version" ] ||
    echo "NOTE: a 0.5 repo does not record its stacks. If this repo uses one, run this again with --stack NAME."
fi
old=""
for f in hooks/guard-shell.sh harness.env owner.env .harness-version; do
  [ ! -f "$target/.cursor/$f" ] || old="$old .cursor/${f%guard-shell.sh}"
done
if [ -n "$old" ]; then
  echo "NOTE: jt-forge 1.0 does not use these 0.5 files. Remove them when nothing in the repo names them:"
  for f in $old; do echo "  $f"; done
  if grep -q '\.cursor/hooks/' "$target/.cursor/hooks.json" 2>/dev/null; then
    echo "  Keep .cursor/hooks/ for now: .cursor/hooks.json still starts it. Run with --agent grok --update first."
  fi
fi
case " $agents " in
  *" antigravity "*) echo "NOTE: Antigravity can block the hooks of a repo until you trust its folder. See docs/agents/antigravity.md" ;;
esac
branch=$(git -C "$target" symbolic-ref --short -q HEAD || true)
case "$branch" in
  main | master) echo "NOTE: the repo is on '$branch'. Create a branch before you commit: git switch -c chore/jt-forge" ;;
esac
echo "Nothing was committed. Review with: git -C '$target' status"
[ "$problems" -eq 0 ]
