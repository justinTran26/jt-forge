#!/usr/bin/env bash
# jt-forge test-first guard. Hook event: preToolUse, matcher "Write".
# Off by default. Turn it on per repo: TDD_GUARD=1 in .cursor/harness.env.
# Rule: the agent can change a source file only when a test file is also changed in the
# work tree (not yet committed). So the agent writes the test first.
# Optional: TDD_GUARD_IGNORE=<regex> in harness.env for more paths that need no test.
# Input  (stdin JSON): {"tool_name": "Write", "tool_input": {...}, "cwd": "...", ...}
# Output (stdout JSON): {"permission": "allow|deny", "user_message": "...", "agent_message": "..."}
# Source: https://docs.grok.com/build/agents-window/hooks (preToolUse)
# Idea: https://github.com/nizos/tdd-guard (MIT). Written again. No code copied. tdd-guard asks a
# model to judge each edit. This guard uses a simple, fast git rule instead.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

allow() { echo '{"permission":"allow"}'; exit 0; }
read_input
top=$(canon_path "$(project_dir)")
git -C "$top" rev-parse --is-inside-work-tree >/dev/null 2>&1 || allow
[ "$(env_get "$top/.cursor/harness.env" TDD_GUARD 0)" = "1" ] || allow

file=$(tool_file)
[ -n "$file" ] || allow
case "$file" in /*) ;; *) file="$top/$file" ;; esac
file=$(canon_path "$file")
rel="${file#"$top"/}"

test_re='(^|/)(__tests__|tests?)/|\.(test|spec)\.[cm]?[jt]sx?$|(^|/)test_[^/]*\.py$|_test\.py$|(^|/)conftest\.py$'
src_re='\.([cm]?[jt]sx?|py)$'
skip_re='\.d\.ts$|\.config\.[cm]?[jt]s$|(^|/)(scripts|\.cursor|migrations|alembic)/|(^|/)__init__\.py$'
extra=$(env_get "$top/.cursor/harness.env" TDD_GUARD_IGNORE "")

[[ "$rel" =~ $test_re ]] && allow
[[ "$rel" =~ $src_re ]] || allow
[[ "$rel" =~ $skip_re ]] && allow
if [ -n "$extra" ] && [[ "$rel" =~ $extra ]]; then allow; fi

# Is a test file changed (or new) in the work tree?
while IFS= read -r line; do
  p="${line:3}"
  p="${p##* -> }"
  p="${p#\"}"
  p="${p%\"}"
  if [[ "$p" =~ $test_re ]]; then allow; fi
done < <(git -C "$top" status --porcelain --untracked-files=all 2>/dev/null)

log_event "$top" tdd-guard "code change before a test" "$rel"
jq -n --arg f "$rel" '{
  permission: "deny",
  user_message: ("TDD guard: blocked an edit to " + $f + ". No test changed yet."),
  agent_message: ("TDD guard (TDD_GUARD=1): write or change a test first. It must fail for the right reason. Then change " + $f + ". Test files: *.test.ts, *.spec.tsx, __tests__/, tests/, test_*.py, *_test.py. If this file needs no test, ask the user.")
}'
