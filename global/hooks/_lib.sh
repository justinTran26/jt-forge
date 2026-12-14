# shellcheck shell=bash
# Shared helpers for the jt-forge hooks. Source this file. Do not run it.
# Hook input and environment variables: https://docs.grok.com/build/agents-window/hooks
#   - Every hook gets JSON on stdin with "workspace_roots" (list of project folders).
#   - Every hook gets the environment variable CURSOR_PROJECT_DIR (the workspace root).
#   - User hooks (~/.cursor/hooks.json) run with ~/.cursor as the working folder.
#     So a hook must find the project folder itself. project_dir does that.

hook_input=""
read_input() { hook_input=$(cat); }

# jqr <filter>: print a value from the hook input. Print nothing on any error.
jqr() { printf '%s' "$hook_input" | jq -r "$1" 2>/dev/null || true; }

# project_dir: print the git top folder of the project (or the folder itself).
project_dir() {
  local d="${CURSOR_PROJECT_DIR:-}"
  [ -n "$d" ] || d=$(jqr '.workspace_roots[0] // empty')
  [ -n "$d" ] || d=$(jqr '.cwd // empty')
  { [ -n "$d" ] && [ -d "$d" ]; } || d="$PWD"
  git -C "$d" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$d"
}

# env_get <file> <KEY> [default]: read KEY=VALUE from a plain file.
# The file is never executed. Quotes around the value are removed.
env_get() {
  local v=""
  if [ -f "$1" ]; then
    v=$(grep -E "^$2=" "$1" | tail -n 1 | cut -d= -f2- | sed -e 's/^["'"'"']//' -e 's/["'"'"']$//')
  fi
  if [ -n "$v" ]; then printf '%s' "$v"; else printf '%s' "${3:-}"; fi
}

current_branch() { git -C "$1" rev-parse --abbrev-ref HEAD 2>/dev/null || true; }
is_protected_branch() { case "$(current_branch "$1")" in main | master) return 0 ;; *) return 1 ;; esac; }

# dirty <dir>: succeed when the work tree has changes (staged, unstaged, or new files).
dirty() { [ -n "$(git -C "$1" status --porcelain 2>/dev/null)" ]; }

# tool_file: print the file path from a preToolUse/postToolUse input for the Write tool.
# The docs show tool_input only for Shell. Other tools use "file_path" (seen in real payloads).
# Also accept "path" and "target_file". tool_input can be an object or a JSON string.
tool_file() {
  # shellcheck disable=SC2016
  jqr '(.tool_input | if type == "string" then (fromjson? // {}) else (. // {}) end) as $t
       | ($t.file_path // $t.path // $t.target_file // .file_path // empty)'
}

# log_event <top> <hook> <text>: note a problem that a hook caught. The stop hook reads
# these notes for the compound step. The file is in the git folder, so it is never committed.
log_event() {
  local gd f
  gd=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 0
  f="$gd/jt-forge-events"
  printf '%s %s: %s\n' "$(date +%H:%M)" "$2" "$(printf '%s' "$3" | tr '\n' ' ' | cut -c1-200)" >>"$f" 2>/dev/null || return 0
  if [ "$(wc -l <"$f" | tr -d ' ')" -gt 20 ]; then
    tail -n 20 "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  fi
}
events_file() { local gd; gd=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) && printf '%s/jt-forge-events' "$gd"; }

# run_timeout <seconds> <outfile> <command...>: run a command with a time limit.
# Return 124 on timeout. Works on macOS (no GNU timeout needed).
run_timeout() {
  local secs="$1" out="$2" pid i=0 rc
  shift 2
  "$@" >"$out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge $((secs * 10)) ]; then
      kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep 0.1
    i=$((i + 1))
  done
  wait "$pid"
  rc=$?
  return "$rc"
}

# find_up <start-dir> <stop-dir> <relative-path>: print the first folder (from start up to stop)
# that contains relative-path.
find_up() {
  local d="$1"
  while :; do
    if [ -e "$d/$3" ]; then printf '%s' "$d"; return 0; fi
    [ "$d" != "$2" ] && [ "$d" != "/" ] || return 1
    d=$(dirname "$d")
  done
}
