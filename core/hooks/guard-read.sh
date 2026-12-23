#!/usr/bin/env bash
# jt-forge guard: block the agent from reading secret files.
# Events: PreToolUse/Read (Claude Code), PreToolUse/read_file (Antigravity),
#         BeforeTool/read_file and read_many_files (Gemini CLI), beforeReadFile (Grok Build).
# Input:  HOOK_FILE, or HOOK_FILES (paths and glob patterns).  Output: emit_decision allow|deny.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks , https://antigravity.google/docs/hooks.md
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 2
# shellcheck source=lib/secret-names.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/secret-names.sh" || exit 2

hook_begin guard

deny_read() { # deny_read <name>
  log_event "$(project_dir)" guard-read "tried to read a secret file" "$1"
  emit_decision deny "Blocked: the agent tried to read a secret file ($1)."
}

# shellcheck disable=SC2153 # HOOK_FILE is not HOOK_FILES
path="$HOOK_FILE"
while [[ "$path" == ?*/ ]]; do path="${path%/}"; done
if is_secret_path "$path"; then deny_read "${path##*/}"; fi
if [ -n "$HOOK_FILES" ]; then
  shopt -s extglob # the agent also accepts patterns such as @(a|b)
  while IFS= read -r entry; do
    if secret_entry "$entry"; then deny_read "$SECRET_NAME"; fi
  done <<<"$HOOK_FILES"
fi
emit_decision allow
