#!/usr/bin/env bash
# jt-forge quality check after each edit. Hook event: postToolUse, matcher "Write".
# Runs fast lint and format checks on the changed file only. Sends errors back to the agent
# as additional_context. Skips a tool that is not installed. Never downloads a tool.
#   JS/TS: eslint and prettier from node_modules/.bin (nearest package folder).
#   Python: ruff check and ruff format --check (.venv/bin or PATH).
#   QUALITY_TYPECHECK=1: also tsc --noEmit (whole project, slow) or mypy/pyright on the file.
# Policy in .cursor/harness.env: QUALITY_ON_EDIT (1 = on), QUALITY_TIMEOUT (seconds per tool, default 15),
# QUALITY_TYPECHECK (0 = off).
# Why postToolUse: afterFileEdit has no output, so it cannot talk to the agent.
# postToolUse can return additional_context.
# Source: https://docs.grok.com/build/agents-window/hooks (postToolUse, afterFileEdit, matchers)
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

none() { echo '{}'; exit 0; }
read_input
top=$(canon_path "$(project_dir)")
pol() { env_get "$top/.cursor/harness.env" "$1" "$2"; }
[ "$(pol QUALITY_ON_EDIT 1)" = "1" ] || none
limit=$(pol QUALITY_TIMEOUT 15)
typecheck=$(pol QUALITY_TYPECHECK 0)

file=$(tool_file)
[ -n "$file" ] || none
case "$file" in /*) ;; *) file="$top/$file" ;; esac
file=$(canon_path "$file")
[ -f "$file" ] || none
case "$file" in "$top"/*) ;; *) none ;; esac
case "$file" in */node_modules/* | */.venv/* | */dist/* | */build/*) none ;; esac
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
  *) none ;;
esac

[ -n "$report" ] || none
[ "$failed" -eq 0 ] || log_event "$top" quality "checks failed on $rel"
jq -n --arg f "$rel" --arg r "$report" '{additional_context: ("Quality check on " + $f + " found problems. Fix them before you continue:" + $r)}'
