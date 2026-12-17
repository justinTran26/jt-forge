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
  git -C "$d" rev-parse --show-toplevel 2>/dev/null || canon_path "$d"
}

# canon_path <path>: resolve symlinks in the deepest existing ancestor directory.
# Keeps paths consistent with git --show-toplevel on macOS (/var -> /private/var).
canon_path() {
  local p="$1" tail="" dir
  while [ ! -d "$p" ]; do
    dir=$(dirname "$p")
    [ "$dir" != "$p" ] || break
    tail="/$(basename "$p")$tail"
    p="$dir"
  done
  if [ -d "$p" ]; then
    p=$(cd "$p" 2>/dev/null && pwd -P) || p="$1"
  fi
  printf '%s%s' "$p" "$tail"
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

# log_event <top> <hook> <summary> [detail]: note a problem that a hook caught. The stop hook reads
# the events file (last 20 lines) and asks for the compound step. The history file keeps "hook: summary"
# across sessions (last 200 lines), so a repeat is marked: the ratchet proposes rules only for repeats.
log_event() {
  local gd f h key n line
  gd=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 0
  f="$gd/jt-forge-events"
  h="$gd/jt-forge-history"
  key="$2: $(printf '%s' "$3" | tr '\n' ' ' | cut -c1-120)"
  n=$(grep -cxF -- "$key" "$h" 2>/dev/null || true)
  line="$key"
  [ -z "${4:-}" ] || line="$line | $(printf '%s' "$4" | tr '\n' ' ' | cut -c1-160)"
  [ "${n:-0}" -eq 0 ] || line="$line (repeat: seen $n time(s) before)"
  printf '%s %s\n' "$(date +%H:%M)" "$line" >>"$f" 2>/dev/null || return 0
  printf '%s\n' "$key" >>"$h" 2>/dev/null || true
  cap_lines "$f" 20
  cap_lines "$h" 200
}
cap_lines() { # cap_lines <file> <max>: keep the last <max> lines.
  [ -f "$1" ] || return 0
  if [ "$(wc -l <"$1" | tr -d ' ')" -gt "$2" ]; then
    tail -n "$2" "$1" >"$1.tmp" && mv "$1.tmp" "$1"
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

# rule_sentence: read text on stdin. Print the first sentence that declares a lasting rule.
# Fail (exit 1) when there is none. Code blocks and inline code are ignored. Questions are ignored.
# "always" and "never" count only at the start of a sentence (after words like "please" or
# "you should"), so "it always fails" and "I never got it" do not match.
rule_sentence() {
  local text s low lead r_phrase r_remember r_stop r_ever r_always r_not
  # shellcheck disable=SC2016 # the backticks are literal
  text=$(awk 'BEGIN { code = 0 } /^[[:space:]]*(```|~~~)/ { code = !code; next } !code { print }' | sed 's/`[^`]*`/ /g')
  lead='^((please|pls|ok|okay|so|and|also|but|hey|btw|note|fyi)[,:]?[[:space:]]+)*'
  r_phrase='(^|[^a-z])(from now on|going forward|from here on|new rule:|add (this|a) rule|make (it|this) a rule)'
  r_remember="${lead}(remember|don.t forget|do not forget)[[:space:]]+(to|that)[[:space:]]"
  r_stop="${lead}(stop|quit)[[:space:]]+(doing|using|adding|writing|putting|making|running|calling|creating)[[:space:]]"
  r_ever="${lead}(do not|don.t)[[:space:]]+ever[[:space:]]"
  r_always="${lead}((you|we)[[:space:]]+(should|must)[[:space:]]+|make sure (to|you)[[:space:]]+|(i want|i.d like|i would like) you to[[:space:]]+)?(always|never)[[:space:]]+[a-z]"
  r_not="${lead}(always|never)[[:space:]]+(mind|the|a|an|been|was|is|seems|works|fails|happens)([^a-z]|$)"
  while IFS= read -r s; do
    s=$(printf '%s' "$s" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    [ -n "$s" ] || continue
    case "$s" in *"?") continue ;; esac
    low=$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]')
    [[ "$low" =~ $r_not ]] && continue
    if [[ "$low" =~ $r_phrase ]] || [[ "$low" =~ $r_remember ]] || [[ "$low" =~ $r_stop ]] ||
      [[ "$low" =~ $r_ever ]] || [[ "$low" =~ $r_always ]]; then
      printf '%s' "$s"
      return 0
    fi
  done < <(printf '%s\n' "$text" | awk '{ gsub(/[.!;]+[[:space:]]/, "&\n"); gsub(/[?][[:space:]]/, "?\n"); print }')
  return 1
}

# pending_rules_file <top>: where remember-detect saves rule sentences for the stop hook.
# In the git folder of the project (never committed), else in ~/.cursor/.jt-forge.
pending_rules_file() {
  local gd
  if gd=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null); then
    printf '%s/jt-forge-remember' "$gd"
  else
    printf '%s/.cursor/.jt-forge/remember-pending' "${HOME:-/tmp}"
  fi
}
