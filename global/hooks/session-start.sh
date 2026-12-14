#!/usr/bin/env bash
# jt-forge hook for sessionStart: add a short git status note to the first context.
# Input  (stdin JSON): {"session_id": "...", "is_background_agent": false, ...}
# Output (stdout JSON): {"additional_context": "..."}
# Source: https://docs.grok.com/build/agents-window/hooks (sessionStart)
# Idea: handoff files and field guides, see CREDITS.md.
# sessionStart does not run in Cloud Agents. Keep the note short: it costs context.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

read_input
top=$(project_dir)
git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo '{}'; exit 0; }

branch=$(current_branch "$top")
note="Git: branch '$branch'."
if is_protected_branch "$top"; then
  note="$note You are on the main branch. Do not commit here. Create a branch first: git switch -c cursor/<topic>."
fi
n=$(git -C "$top" status --porcelain 2>/dev/null | grep -c . || true)
[ "$n" -eq 0 ] || note="$note $n uncommitted file(s)."
if [ -f "$top/.cursor/owner.env" ]; then
  owner_email=$(env_get "$top/.cursor/owner.env" OWNER_EMAIL "")
  cfg=$(git -C "$top" config user.email 2>/dev/null || true)
  if [ -n "$owner_email" ] && [ "$cfg" != "$owner_email" ]; then
    note="$note WARNING: git user.email is '$cfg'. It must be '$owner_email'. Fix it before you commit."
  fi
fi
if [ -f "$top/.cursor/handoff.local.md" ]; then
  note="$note A handoff file exists: .cursor/handoff.local.md. Read it first."
fi
jq -n --arg c "$note" '{additional_context: $c}'
