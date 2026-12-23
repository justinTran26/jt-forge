#!/usr/bin/env bash
# jt-forge quality check after each file edit.
# Runs fast lint and format checks on the changed file only. Sends errors back to the agent
# as context. Skips a tool that is not installed. Never downloads a tool.
#   JS/TS: eslint and prettier from node_modules/.bin (nearest package folder).
#   Python: ruff check and ruff format --check (.venv/bin or PATH).
#   QUALITY_TYPECHECK=1: also tsc --noEmit (whole project, slow) or mypy/pyright on the file.
# Policy in .harness/harness.env: QUALITY_ON_EDIT (1 = on), QUALITY_TIMEOUT (seconds per tool, default 15),
# QUALITY_TYPECHECK (0 = off).
# Events: PostToolUse (Claude Code, Antigravity), AfterTool (Gemini CLI), postToolUse (Grok Build).
#   Why not afterFileEdit on Grok Build: it has no output, so it cannot talk to the agent.
# Input:  HOOK_FILE.  Output: emit_context, or emit_none.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks ,
#         https://antigravity.google/docs/hooks
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 0

hook_begin side
top=$(canon_path "$(project_dir)")
[ "$(policy_get "$top" QUALITY_ON_EDIT 1)" = "1" ] || emit_none
limit=$(policy_get "$top" QUALITY_TIMEOUT 15)
typecheck=$(policy_get "$top" QUALITY_TYPECHECK 0)

file="$HOOK_FILE"
[ -n "$file" ] || emit_none
case "$file" in /*) ;; *) file="$top/$file" ;; esac
file=$(canon_path "$file")
[ -f "$file" ] || emit_none
case "$file" in "$top"/*) ;; *) emit_none ;; esac
case "$file" in */node_modules/* | */.venv/* | */dist/* | */build/*) emit_none ;; esac
dir=$(dirname "$file")
rel="${file#"$top"/}"

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
report=""
failed=0
check() { # check <label> <workdir> <command...>
  local label="$1" wd="$2" rc
  shift 2
  (cd "$wd" && run_timeout "$limit" "$tmp" "$@")
  rc=$?
  if [ "$rc" -eq 124 ]; then
    report="$report
[$label] timed out after ${limit}s. Skipped."
  elif [ "$rc" -ne 0 ]; then
    failed=1
    report="$report
[$label] failed:
$(head -n 30 "$tmp")"
  fi
}

case "$file" in
  *.ts | *.tsx | *.js | *.jsx | *.mjs | *.cjs)
    pkg=$(find_up "$dir" "$top" node_modules/.bin) || pkg=""
    if [ -n "$pkg" ]; then
      bin="$pkg/node_modules/.bin"
      [ ! -x "$bin/eslint" ] || check eslint "$pkg" "$bin/eslint" --no-warn-ignored "$file"
      [ ! -x "$bin/prettier" ] || check prettier "$pkg" "$bin/prettier" --check --log-level warn "$file"
      if [ "$typecheck" = "1" ] && [ -x "$bin/tsc" ] && [ -f "$pkg/tsconfig.json" ]; then
        check tsc "$pkg" "$bin/tsc" --noEmit -p tsconfig.json
      fi
    fi
    ;;
  *.py)
    vdir=$(find_up "$dir" "$top" .venv/bin) && vbin="$vdir/.venv/bin" || vbin=""
    tool() { if [ -n "$vbin" ] && [ -x "$vbin/$1" ]; then printf '%s' "$vbin/$1"; else command -v "$1" 2>/dev/null; fi; }
    ruff=$(tool ruff)
    if [ -n "$ruff" ]; then
      check "ruff check" "$dir" "$ruff" check --quiet "$file"
      check "ruff format" "$dir" "$ruff" format --check --quiet "$file"
    fi
    if [ "$typecheck" = "1" ]; then
      mypy=$(tool mypy)
      pyright=$(tool pyright)
      if [ -n "$mypy" ]; then check mypy "$dir" "$mypy" "$file"
      elif [ -n "$pyright" ]; then check pyright "$dir" "$pyright" "$file"; fi
    fi
    ;;
  *) emit_none ;;
esac

[ -n "$report" ] || emit_none
[ "$failed" -eq 0 ] || log_event "$top" quality "checks failed" "$rel"
emit_context "Quality check on $rel found problems. Fix them before you continue:$report"
