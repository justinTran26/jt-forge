# shellcheck shell=bash
# Shared helpers for the jt-forge hooks: input, policy files, git, events, timeouts.
# Source this file. Do not run it. It also loads the usage log (usage_record) from usage.sh, and the hook
# API (hook_begin, emit_*) from protocol.sh.
# Hook input: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#   https://docs.grok.com/build/agents-window/hooks , https://antigravity.google/docs/hooks

hook_input=""
read_input() { hook_input=$(cat); }

# jqr <filter>: print a value from the hook input. Print nothing on any error.
jqr() { printf '%s' "$hook_input" | jq -r "$1" 2>/dev/null || true; }

# harness_home: print the machine folder of jt-forge.
harness_home() { printf '%s' "${HARNESS_HOME:-${HOME:-/tmp}/.harness}"; }

# hint_dir: print the git top folder of the project folder that the agent names (or the folder itself).
# A hook can start in any folder.
hint_dir() {
  local d="$HOOK_PROJECT_HINT"
  { [ -n "$d" ] && [ -d "$d" ]; } || d="$PWD"
  git -C "$d" rev-parse --show-toplevel 2>/dev/null || canon_path "$d"
}

# project_dir: print the folder that the hooks work on. This is hint_dir, except when the session moved into
# another worktree of the same repo. Then only "cwd" names that worktree.
# Source: https://code.claude.com/docs/en/worktrees
project_dir() {
  local top moved
  top=$(hint_dir)
  if [ -n "$HOOK_CWD" ] && [ "$HOOK_CWD" != "$top" ] && [ -d "$HOOK_CWD" ]; then
    moved=$(git -C "$HOOK_CWD" rev-parse --show-toplevel 2>/dev/null || true)
    if [ -n "$moved" ] && [ "$moved" != "$top" ] && [ "$(git_common_dir "$moved")" = "$(git_common_dir "$top")" ]; then
      top="$moved"
    fi
  fi
  printf '%s' "$top"
}

# git_common_dir <folder>: print the git folder that all worktrees of the repo share. Fail without a repo.
git_common_dir() {
  local dir
  dir=$(git -C "$1" rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$dir" in /*) ;; *) dir="$1/$dir" ;; esac
  (cd "$dir" 2>/dev/null && pwd -P)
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

# harness_file <top> <name>: print the path of a jt-forge file of the repo. Fail when there is none.
# Looks in .harness/ first, then in .cursor/ (the layout of version 0.5).
harness_file() {
  local d
  [ -n "$1" ] || return 1
  for d in .harness .cursor; do
    if [ -f "$1/$d/$2" ]; then printf '%s' "$1/$d/$2"; return 0; fi
  done
  return 1
}
# policy_get <top> <KEY> [default]: read a policy key of the repo (harness.env).
policy_get() { env_get "$(harness_file "$1" harness.env)" "$2" "${3:-}"; }
# owner_get <top> <KEY>: read a key of the commit identity of the repo (owner.env).
owner_get() { env_get "$(harness_file "$1" owner.env)" "$2" ""; }

current_branch() { git -C "$1" rev-parse --abbrev-ref HEAD 2>/dev/null || true; }
is_protected_branch() { case "$(current_branch "$1")" in main | master) return 0 ;; *) return 1 ;; esac; }

# branch_command <top>: print the command that creates a work branch, for a hint.
# The prefix is BRANCH_PREFIX in harness.env, else the agent id.
branch_command() {
  local prefix
  prefix=$(policy_get "$1" BRANCH_PREFIX "${HARNESS_AGENT:-feat}")
  printf 'git switch -c %s/<topic>' "${prefix%/}"
}

# dirty <dir>: succeed when the work tree has changes (staged, unstaged, or new files).
dirty() { [ -n "$(git -C "$1" status --porcelain 2>/dev/null)" ]; }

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

# remember_steps: what the agent does with a lasting rule (remember-detect.sh and stop-verify.sh).
remember_steps() {
  printf '%s' "Use the remember skill. Write it as one rule, pick the scope, research it, and check for conflicts. Show the user the PR text before you run propose-rule.sh. Do not edit rule files in place."
}

# pending_rules_file <top>: where remember-detect saves rule sentences for the stop hook.
# In the git folder of the project (never committed), else in the machine folder of jt-forge.
pending_rules_file() {
  local gd
  if gd=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null); then
    printf '%s/jt-forge-remember' "$gd"
  else
    printf '%s/state/remember-pending' "$(harness_home)"
  fi
}

# shellcheck source=usage.sh
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/usage.sh"

# Keep this last: a guard blocks when the load fails.
# shellcheck source=protocol.sh
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/protocol.sh"
