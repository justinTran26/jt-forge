#!/usr/bin/env bash
# Pull the latest jt-forge main and install the machine layer again.
# It installs the same agents as before (from $HARNESS_HOME/state/manifest), else each agent it finds.
# Use it after you merge a rule PR. Safe to run again (install-global.sh is idempotent).
#
# Usage: scripts/sync-global.sh [--dry-run]
#   --dry-run  show the new commits and what install-global.sh would change. Change nothing.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dry=0
for a in "$@"; do
  case "$a" in
    --dry-run) dry=1 ;;
    -h | --help)
      sed -n '2,8p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $a" >&2
      exit 2
      ;;
  esac
done

cd "$here/.."
die() { echo "sync-global: $*" >&2; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || die "switch the jt-forge clone to main first."
[ -z "$(git status --porcelain)" ] || die "the jt-forge clone has uncommitted changes. Commit or stash them first."
git fetch -q origin main || die "git fetch origin main failed."
echo "New commits on origin/main:"
git log --oneline HEAD..origin/main | sed 's/^/  /'

# The installed agents, as flags for install-global.sh.
set --
manifest="${HARNESS_HOME:-$HOME/.harness}/state/manifest"
if [ -f "$manifest" ]; then
  while IFS=$'\t' read -r kind agent; do
    [ "$kind" != A ] || set -- "$@" --agent "$agent"
  done <"$manifest"
fi

if [ "$dry" -eq 1 ]; then
  tmp=$(mktemp -d)
  trap 'git worktree remove --force "$tmp/wt" 2>/dev/null || true; rm -rf "$tmp"' EXIT
  git worktree add -q --detach "$tmp/wt" origin/main
  "$tmp/wt/scripts/install-global.sh" "$@" --dry-run
  echo "sync-global: dry run. Nothing changed."
  exit 0
fi
git merge -q --ff-only origin/main || die "main cannot fast-forward. Fix the clone by hand."
scripts/install-global.sh "$@"
echo "sync-global: done. Grok Build: paste core/rules/user-rules.md into the user rules again if it changed."
