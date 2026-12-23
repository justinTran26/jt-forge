#!/usr/bin/env bash
# jt-forge hook: add a short git status note to the first context of a session.
# Events: SessionStart (Claude Code, Antigravity, Gemini CLI), sessionStart (Grok Build).
# Input:  the project folder.  Output: emit_context, or emit_none.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks ,
#         https://antigravity.google/docs/hooks
# Idea: handoff files and field guides, see CREDITS.md.
# It does not run in Grok Build Cloud Agents. Keep the note short: it costs context.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 0

hook_begin side
usage_record start -
top=$(project_dir)
git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1 || emit_none

branch=$(current_branch "$top")
note="Git: branch '$branch'."
if is_protected_branch "$top"; then
  note="$note You are on the main branch. Do not commit here. Create a branch first: $(branch_command "$top")."
fi
n=$(git -C "$top" status --porcelain 2>/dev/null | grep -c . || true)
[ "$n" -eq 0 ] || note="$note $n uncommitted file(s)."
if harness_file "$top" owner.env >/dev/null; then
  owner_email=$(owner_get "$top" OWNER_EMAIL)
  cfg=$(git -C "$top" config user.email 2>/dev/null || true)
  if [ -n "$owner_email" ] && [ "$cfg" != "$owner_email" ]; then
    note="$note WARNING: git user.email is '$cfg'. It must be '$owner_email'. Fix it before you commit."
  fi
fi
if handoff=$(harness_file "$top" handoff.local.md); then
  note="$note A handoff file exists: ${handoff#"$top"/}. Read it first."
fi
emit_context "$note"
