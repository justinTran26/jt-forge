#!/usr/bin/env bash
# Generate the Claude Code plugin files in adapters/claude/plugin/ from core/ and adapters/claude/.
#
# Usage: scripts/build.sh [--check]
#   --check  change nothing. Exit 1 and name each generated file that is stale.
#
# Docs: https://code.claude.com/docs/en/plugins-reference
set -euo pipefail

HARNESS_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
check=0
for a in "$@"; do
  case "$a" in
    --check) check=1 ;;
    -h | --help)
      sed -n '2,7p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $a" >&2
      exit 2
      ;;
  esac
done

# shellcheck source=lib/render.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/render.sh"

dest="$HARNESS_ROOT/adapters/claude/plugin"
new=$(mktemp -d)
trap 'rm -rf "${new:?}"' EXIT
mkdir -p "$new/agents"
# shellcheck disable=SC2016 # Claude Code expands this variable
render_hooks claude '"${CLAUDE_PLUGIN_ROOT}"/core/hooks' >"$new/hooks.json"
for src in "$HARNESS_ROOT"/core/agents/*.md; do
  render_agent claude "$src" >"$new/agents/$(basename "$src")"
done

list() { # list <folder>: the files in it, or nothing when it does not exist
  [ -d "$1" ] || return 0
  (cd "$1" && find . -type f ! -name .DS_Store | sed 's|^\./||')
}
stale=0
while IFS= read -r rel; do
  if [ -f "$new/$rel" ] && cmp -s "$new/$rel" "$dest/$rel"; then continue; fi
  stale=$((stale + 1))
  if [ "$check" -eq 1 ]; then
    echo "STALE   adapters/claude/plugin/$rel" >&2
  elif [ -f "$new/$rel" ]; then
    mkdir -p "$(dirname "$dest/$rel")"
    cat "$new/$rel" >"$dest/$rel"
    echo "wrote   adapters/claude/plugin/$rel"
  else # its source is gone
    rm -f "${dest:?}/${rel:?}"
    echo "removed adapters/claude/plugin/$rel"
  fi
done < <({ list "$new"; list "$dest"; } | LC_ALL=C sort -u)

if [ "$stale" -eq 0 ]; then
  echo "build: up to date"
elif [ "$check" -eq 1 ]; then
  echo "build: $stale stale file(s). Run scripts/build.sh and commit the result." >&2
  exit 1
fi
