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
