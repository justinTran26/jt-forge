#!/usr/bin/env bash
# jt-forge guard: allow, ask, or deny a shell command before it runs.
# Events: PreToolUse/Bash (Claude Code), PreToolUse/run_command and manage_task (Antigravity),
#         BeforeTool/run_shell_command (Gemini CLI), beforeShellExecution (Grok Build).
# Input:  HOOK_COMMAND, HOOK_CWD.  Output: emit_decision allow|ask|deny.
# Source: https://code.claude.com/docs/en/hooks , https://geminicli.com/docs/hooks/reference/ ,
#         https://docs.grok.com/build/agents-window/hooks , https://antigravity.google/docs/hooks.md
# Needs: jq, git. Policy file (optional): <repo>/.harness/harness.env
#
# lib/shell-text.sh splits the command line into simple commands and calls sh_command for each one.
# The rules read the words of that command. Over the whole line, deny beats ask, and ask beats allow.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/common.sh" || exit 2
# shellcheck source=lib/secret-names.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/secret-names.sh" || exit 2
# shellcheck source=lib/shell-text.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib/shell-text.sh" || exit 2

hook_begin guard
cmd="$HOOK_COMMAND"
cwd="$HOOK_CWD"
{ [ -n "$cwd" ] && [ -d "$cwd" ]; } || cwd=$(project_dir)
top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)
pm_js=$(policy_get "$top" PACKAGE_MANAGER_JS)
pm_py=$(policy_get "$top" PACKAGE_MANAGER_PY)
if [ -n "$top" ] && [ -x "$top/scripts/trash" ]; then
  trash_hint="./scripts/trash <path>"
else
  # shellcheck disable=SC2088 # text for a message, not a path to open
  trash_hint="~/.harness/bin/trash <path>"
fi

# ---------- answers ----------

# deny <rule number> <user message> <agent message>, ask <rule number> <user message>:
# note an answer. The lowest rule number wins.
deny_rule="" deny_user="" deny_agent="" ask_rule="" ask_user=""
deny() {
  if [ -z "$deny_rule" ] || [ "$1" -lt "$deny_rule" ]; then deny_rule="$1" deny_user="$2" deny_agent="$3"; fi
}
ask() {
  if [ -z "$ask_rule" ] || [ "$1" -lt "$ask_rule" ]; then ask_rule="$1" ask_user="$2"; fi
}
answer() {
  if [ -n "$deny_rule" ]; then
    [ -z "$top" ] || log_event "$top" guard-shell "$deny_user" "Command: $cmd"
    emit_decision deny "$deny_user" "$deny_agent"
  fi
  if [ -n "$ask_rule" ]; then
    emit_decision ask "$ask_user" "Wait for the user to approve. Do not retry in another form."
  fi
  emit_decision allow
}
deny_no_verify() { deny 10 "Blocked: --no-verify." "Do not skip hooks. Fix the failing check."; }
deny_author() { deny 34 "Blocked: custom commit author." "Do not set an author. Use the git identity that is configured in this repo."; }
deny_secret() { deny 50 "Blocked: reading a secret file." "Do not read secret files. Use the name of the environment variable. Ask the user if you need a value."; }
deny_add() { deny 51 "Blocked: adding a secret file to git." "Do not commit secret files. Add the name to .gitignore."; }
deny_config() { deny 15 "Blocked: git config override." "Do not override hooks or aliases on the command line."; }
ask_destructive() { ask 82 "Destructive command. Approve?"; }
ask_long() { ask 91 "This command is too long to check. Approve?"; }
deny_force() { deny 20 "Blocked: force push or remote delete." "Never force push or delete remote branches."; }
deny_merge() { deny 22 "Blocked: merge." "Only the user merges pull requests."; }
ask_rm() { ask 71 "Agent wants to delete a file with rm. Approve? (Better: $trash_hint.)"; }
deny_rm() { deny 70 "Blocked: recursive rm. Use trash." "Do not use rm -r. Move the path to the trash instead: $trash_hint. Only folders that a command rebuilds (node_modules, dist, build, .expo, coverage) can be removed with rm -r."; }
sh_deep() { ask 90 "This command is too deeply nested to check. Approve?"; }

# ---------- one simple command ----------

# Variables that earlier commands of the line set (export GIT_DIR=x; git commit).
env_repo=0 env_author=0 env_skip=0 env_config=0 keep_env=0
note_env() { # note_env <NAME=value>
  case "$1" in
    GIT_DIR=* | GIT_WORK_TREE=*) env_repo=1 ;;
    GIT_AUTHOR_NAME=* | GIT_AUTHOR_EMAIL=* | GIT_COMMITTER_NAME=* | GIT_COMMITTER_EMAIL=*) env_author=1 ;;
    GIT_CONFIG_*=* | GIT_CONFIG=*) env_config=1 ;;
    HUSKY=0 | SKIP=?*) env_skip=1 ;;
  esac
}

# takes_next <option> <letters> <long options>: succeed when the value of the option is the next word.
# <letters>: the short options with a value. In "-nu", the "u" is last, so its value comes next.
takes_next() {
  local rest
  case "$1" in
    --*=*) return 1 ;;
    --*) case " $3 " in *" $1 "*) return 0 ;; *) return 1 ;; esac ;;
  esac
  [ -n "$2" ] || return 1
  rest="${1#-}"
  while [ -n "$rest" ]; do
    case "$2" in *"${rest:0:1}"*) [ "${#rest}" -eq 1 ]; return ;; esac
    rest="${rest:1}"
  done
  return 1
}

# set_name <word>: set name to the program: the last part of the path, in small letters.
# (The default macOS file system also runs "RM".)
set_name() {
  name="${1##*/}"
  case "$name" in *[[:upper:]]*) name=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]') ;; esac
}

sh_command() {
  while [ $# -gt 0 ]; do
    case "$1" in
      if | then | else | elif | do | while | until | '!' | '{' | '}' | fi | 'done' | 'esac' | coproc) shift ;;
      function) shift; [ $# -eq 0 ] || shift ;;
      *) break ;;
    esac
  done
  case "${1:-}" in
    "" | *[!a-z0-9_-]* | sudo | doas | env | exec | nice | time | timeout | gtimeout | stdbuf | caffeinate | watch | xcrun | command | builtin | nohup | setsid | noglob | nocorrect)
      run_words "$@"
      ;;
    *) # the usual case: a plain program name, with nothing in front of it
      check_program "$@"
      keep_env=0
      ;;
  esac
}

is_assignment() { [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?= ]]; }

# run_words <word>...: unwrap sudo, env, and similar programs. Then check the program that runs.
# Set more=1 before the call when the program gets more arguments that are not known (xargs).
run_words() {
  local name="" old_repo="$env_repo" old_author="$env_author" old_skip="$env_skip" old_config="$env_config" SH_DIR_OLD="$SH_DIR"
  local letters long text own_dir=0
  while [ $# -gt 0 ]; do
    if [[ "$1" == *=* ]] && is_assignment "$1"; then
      note_env "$1"
      shift
      # Without a program, the variables stay for the next commands.
      [ $# -gt 0 ] || [ -n "$name" ] || { check_inputs ""; return 0; }
      continue
    fi
    set_name "$1"
    long=""
    case "$name" in
      sudo) letters=ughpCTUDRrt long="--user --group --host --prompt --chdir --chroot --role --type --other-user --close-from --command-timeout" ;;
      doas) letters=uC ;;
      env) letters=uCPS long="--unset --chdir --split-string" ;;
      exec) letters=a ;;
      nice) letters=n long="--adjustment" ;;
      time) letters=fo long="--format --output" ;;
      timeout | gtimeout) letters=sk long="--signal --kill-after" ;;
      stdbuf) letters=ioe long="--input --output --error" ;;
      caffeinate) letters=tw ;;
      watch) letters=nq long="--interval --equexit" ;;
      xcrun) letters="" long="--sdk --toolchain" ;;
      command | builtin | nohup | setsid | noglob | nocorrect) letters="" ;;
      *) break ;;
    esac
    if [ "$name" = env ] && [ $# -eq 1 ]; then
      ask 55 "This prints every environment variable. It can show secrets. Approve?"
    fi
    shift
    while [ $# -gt 0 ]; do
      case "$1" in
        --) shift; break ;;
        -*) ;;
        *) break ;;
      esac
      case "$name:$1" in
        command:-*[vV]*) return 0 ;; # it only looks for the program
        env:-S?* | env:--split-string=*)
          text="${1#-S}"
          shift
          run_nested "${text#--split-string=} $*"
          restore_env
          return 0
          ;;
        env:-S | env:--split-string)
          shift
          run_nested "$*"
          restore_env
          return 0
          ;;
        env:-C?* | sudo:-D?*) change_dir "${1:2}"; own_dir=1 ;;
        env:--chdir=* | sudo:--chdir=*) change_dir "${1#*=}"; own_dir=1 ;;
        env:-C | env:--chdir | sudo:-D | sudo:--chdir) change_dir "${2:-}"; own_dir=1 ;;
      esac
      if takes_next "$1" "$letters" "$long" && [ $# -gt 1 ]; then shift; fi
      shift
    done
    case "$name" in
      timeout | gtimeout) [ $# -eq 0 ] || shift ;; # the time
      watch)
        run_nested "$*"
        restore_env
        return 0
        ;;
    esac
    name="$name " # not empty: a variable now belongs to one command
  done
  if [ $# -gt 0 ]; then
    shift
    check_program "$name" "$@"
  else
    check_inputs ""
  fi
  restore_env
}
restore_env() { # the variables in front of a command do not stay. "export" sets keep_env.
  if [ "$keep_env" -eq 1 ]; then keep_env=0; else env_repo="$old_repo" env_author="$old_author" env_skip="$old_skip" env_config="$old_config"; fi
  [ "$own_dir" -eq 0 ] || SH_DIR="$SH_DIR_OLD"
}
run_nested() { # check a text that a new shell runs
  local SH_DIR="$SH_DIR"
  sh_nested "$1"
}

more=0
check_program() { # check_program <program> <argument>...
  local name="$1" word
  shift
  case "$name" in
    git)
      check_git "$@"
      return 0
      ;;
    gh) check_gh "$@"; return 0 ;; # it also checks the words
    rm) check_rm "$@" ;;
    unlink) ask_rm ;;
    xargs) check_xargs "$@"; return 0 ;;
    find | gfind) check_find "$@"; return 0 ;;
    bash | sh | zsh | dash | ksh | fish) check_shell "$@"; return 0 ;;
    eval) # in this shell: "cd" and "export" in the text stay
      sh_nested "$*"
      keep_env=1
      ;;
    trap) [ $# -eq 0 ] || run_nested "$1" ;;
    su) check_su "$@" ;;
    source | .)
      case "${1:-}" in
        /dev/stdin | -) SH_FEEDS=shell ;;
        propose-rule.sh | */propose-rule.sh) shift; check_propose "$@" ;;
      esac
      ;;
    ssh | scp | sftp) check_ssh "$name" "$@"; return 0 ;;
    python | python[0-9]* | node | ruby | perl | php) check_script "$name" "$@"; return 0 ;;
    cd | pushd | popd) check_cd "$name" "$@" ;;
    export | declare | typeset | readonly | local)
      for word in "$@"; do note_env "$word"; done
      keep_env=1
      return 0
      ;;
    printenv) [ $# -gt 0 ] || ask 55 "This prints every environment variable. It can show secrets. Approve?" ;;
    propose-rule.sh) check_propose "$@" ;;
    npm | yarn | pnpm | bun | npx | pnpx | bunx | pip | pip3 | pipx | poetry | uv) check_manager "$name" ;;
    echo | printf) SH_ECHO="${*//\\n/$sh_nl}" ;;
  esac
  check_words "$name" "$@"
}

# ---------- programs that run other text ----------

check_shell() { # the arguments of bash, sh, and similar shells
  local code=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --) shift; break ;;
      --command=*) run_nested "${1#*=}"; return 0 ;;
      --command) code=1 ;;
      --rcfile | --init-file) [ $# -lt 2 ] || shift ;;
      --*) ;;
      -) break ;;
      [-+]*)
        case "$1" in -*c*) code=1 ;; esac
        case "$1" in *[oO]) [ $# -lt 2 ] || shift ;; esac
        ;;
      *) break ;;
    esac
    shift
  done
  if [ "$code" -eq 1 ]; then
    if [ $# -eq 0 ]; then # the text comes from the input of xargs
      sh_deep
      return 0
    fi
    run_nested "$1"
    shift
  else
    case "${1:-}" in
      "" | - | /dev/stdin) SH_FEEDS=shell ;;
      propose-rule.sh | */propose-rule.sh)
        shift
        check_propose "$@"
        ;;
    esac
  fi
  check_words shell "$@"
}

check_su() {
  while [ $# -gt 1 ]; do
    case "$1" in -c | --command) run_nested "$2" ;; esac
    shift
  done
}

check_xargs() {
  local more=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --) shift; break ;;
      -*) ;;
      *) break ;;
    esac
    if takes_next "$1" EIJLnPRSsadf "--max-args --max-procs --max-lines --max-chars --replace --delimiter --arg-file --eof" && [ $# -gt 1 ]; then
      shift
      check_words xargs "$1"
    fi
    shift
  done
  [ $# -eq 0 ] || run_words "$@"
}

# "find -name .env" prints names, not content. Then the names in the pattern are allowed.
# But a pipe, a file, or $( ) can give the found names to a program that reads the files.
find_only_prints() {
  local word text="${cmd//||/}"
  for word in "$@"; do
    case "$word" in -exec* | -ok* | -delete | -fprint* | -fls) return 1 ;; esac
  done
  # shellcheck disable=SC2016 # text of the command
  case "${text//2>\/dev\/null/}" in *['|`>']* | *'$('* | *'<('*) return 1 ;; esac
}

check_find() {
  local inner more=1 names=0
  if find_only_prints "$@"; then names=1; fi
  while [ $# -gt 0 ]; do
    case "$1" in
      -exec | -execdir | -ok | -okdir)
        shift
        inner=()
        while [ $# -gt 0 ] && [ "$1" != ";" ] && [ "$1" != "+" ]; do
          inner+=("$1")
          shift
        done
        [ "${#inner[@]}" -eq 0 ] || run_words "${inner[@]}"
        ;;
      -delete) ask 72 "Agent wants to delete files with find -delete. Approve?" ;;
      -name | -iname | -path)
        if [ "$names" -eq 1 ] && [ $# -gt 1 ]; then shift; fi
        ;;
      *) check_words find "$1" ;;
    esac
    [ $# -eq 0 ] || shift
  done
  check_inputs find
}

# The raw text of a secret name in a script. A part before the dot is needed for *.key and *.keystore.
name_end='($|[[:space:]"'"'"';&|()<>`])'
secret_re='(^|[[:space:]"'"'"'/=])\.env($|[^A-Za-z0-9_])|id_rsa|\.(pem|p8|p12|jks)'"$name_end"'|\.mobileprovision|credentials\.json'
secret_re="$secret_re"'|(^|[^A-Za-z0-9_.-])(id_ed25519($|[^A-Za-z0-9_-])|secrets\.json'"$name_end"')'
secret_re="$secret_re"'|\.(ssh|aws|gnupg)(/|'"$name_end"')'
ssh_text_re='\.ssh/([A-Za-z0-9_.-]*\.pub|known_hosts|config)'"$name_end"
secret_re="$secret_re"'|[^[:space:]"'"'"'/=\\;&|()<>`]\.(key|keystore)'"$name_end"
sh_script() { # sh_script <text>: a script for python, node, and similar programs
  local text="$1" ex
  for ex in .env.example .env.sample .env.template; do text="${text//$ex/}"; done
  while [[ "$text" =~ $ssh_text_re ]]; do ex=".ssh/${BASH_REMATCH[1]}"; text="${text//"$ex"/}"; done
  shopt -s nocasematch
  if [[ "$text" =~ $secret_re ]]; then deny_secret; fi
  shopt -u nocasematch
}

check_script() { # check_script <program> <argument>...
  local name="$1" flags long="--eval" code=0 operand=""
  shift
  case "$name" in
    python*) flags=c ;;
    node) flags=ep long="--eval --print" ;;
    php) flags=rBRE long="--run" ;;
    *) flags=eE ;;
  esac
  case "$name:${1:-}:${2:-}" in python*:-m:pip) check_manager pip ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --eval=* | --print=* | --run=*) code=1; sh_script "${1#*=}" ;;
      -) operand="-" ;;
      --env-file) [ $# -lt 2 ] || shift ;; # the program reads it, not the agent
      -*)
        if takes_next "$1" "$flags" "$long"; then
          code=1
          [ $# -lt 2 ] || { shift; sh_script "$1"; }
        elif [[ "$1" == -[$flags]?* ]]; then
          code=1
          sh_script "${1:2}"
        else
          check_words "$name" "$1"
        fi
        ;;
      *)
        [ "$operand" = "-" ] || operand="$1"
        check_words "$name" "$1"
        ;;
    esac
    shift
  done
  if [ "$code" -eq 0 ]; then
    case "$operand" in "" | - | /dev/stdin) SH_FEEDS=script ;; esac
  fi
  check_inputs "$name"
}

# check_ssh <ssh|scp|sftp> <argument>...: the program reads the key file of -i, not the agent. The other words
# count. The options end at the first word without "-": after it come files, or a command for the other computer.
check_ssh() {
  local name="$1" letters before
  shift
  case "$name" in
    ssh) letters=BbcDEeFIiJLlmOopQRSWw ;;
    scp) letters=cDFiJloPSX ;;
    *) letters=BbcDFiJloPRSsX ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in -- | - | "" | [!-]*) break ;; esac
    before="${1%%i*}"
    if [ "$before" = "$1" ] || [[ "$before" == *[$letters]* ]]; then # no -i in this word
      check_words "$name" "$1"
      if takes_next "$1" "$letters" "" && [ $# -gt 1 ]; then
        shift
        check_words "$name" "$1"
      fi
    elif [ "$before" = "${1%i}" ] && [ $# -gt 1 ]; then
      shift # the key is the next word. Else it is in this word.
    fi
    shift
  done
  check_words "$name" "$@"
}

# ---------- folders ----------

# change_dir <path>: SH_DIR becomes the new folder. It becomes empty when the folder is not known:
# the path needs the shell, or it is not an existing folder.
change_dir() {
  local dir="$1"
  # shellcheck disable=SC2088 # compare with the text of the command
  case "$dir" in
    *'$'*) SH_DIR=""; return 0 ;;
    '~' | '~/'*) dir="${HOME:-}${dir#\~}" ;;
    '~'*) SH_DIR=""; return 0 ;;
  esac
  case "$dir" in
    /*) ;;
    *) dir="${SH_DIR:+$SH_DIR/$dir}" ;;
  esac
  if [ -n "$dir" ] && [ -d "$dir" ]; then SH_DIR="$dir"; else SH_DIR=""; fi
}

last_dir="" pushed_dir=""
check_cd() { # check_cd <cd|pushd|popd> [<argument>...]
  local from="$SH_DIR" name="$1"
  shift
  while [ $# -gt 0 ]; do
    case "$1" in --) shift; break ;; -?*) shift ;; *) break ;; esac
  done
  case "$name:${1:-}" in
    popd:*) SH_DIR="$pushed_dir" ;;
    cd:-) SH_DIR="$last_dir" ;;
    cd:) change_dir "${HOME:-}" ;;
    pushd: | pushd:+*) SH_DIR="" ;;
    *) change_dir "$1" ;;
  esac
  last_dir="$from"
  [ "$name" != pushd ] || pushed_dir="$from"
}

# ---------- git and GitHub ----------

check_config() { # check_config <key=value>: a setting on the command line (git -c)
  shopt -s nocasematch
  case "$1" in
    core.hookspath | core.hookspath=* | alias.*) deny_config ;;
    user.name | user.name=* | user.email | user.email=* | author.* | committer.*) author=1 ;;
  esac
  shopt -u nocasematch
}

# top_of <folder>: set TOP to the top folder of the repo. TOP is empty when there is no repo.
# Each lookup starts git, so a line with very many lookups gets an ask.
top_dir="" TOP="" lookups=0
count_lookup() {
  lookups=$((lookups + 1))
  [ "$lookups" -le 40 ] || { ask_long; return 1; }
}
top_of() {
  [ "$top_dir" != "$1" ] || return 0
  top_dir="$1" TOP=""
  count_lookup || return 0
  TOP=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null || true)
}

# The branch after "git switch" or "git checkout" earlier in the line. The guard runs before the
# command, so git still shows the old branch. "?" is a branch that the guard cannot read.
moved_top=() moved_to=() made="|"
set_branch() { # set_branch <name>: the repo in SH_DIR is now on this branch
  top_of "$SH_DIR"
  moved_top+=("${TOP:-$SH_DIR}")
  moved_to+=("$1")
}
find_branch() { # set BRANCH to the new branch of the repo in SH_DIR. It is empty when there was no switch.
  local i="${#moved_to[@]}"
  BRANCH=""
  [ "$i" -gt 0 ] || return 0
  top_of "$SH_DIR"
  while [ "$i" -gt 0 ]; do
    i=$((i - 1))
    if [ "${moved_top[$i]}" = "${TOP:-$SH_DIR}" ]; then BRANCH="${moved_to[$i]}"; return 0; fi
  done
}
on_protected() { # succeed when the repo in SH_DIR is on main or master at this point of the line
  find_branch
  case "$BRANCH" in
    "") is_protected_branch "$SH_DIR" ;;
    main | master) return 0 ;;
    *) return 1 ;;
  esac
}
has_branch() { # has_branch <name> [remote]: with "remote", also a branch that git can fetch from a remote copy
  local ref
  case "$made" in *"|$1|"*) return 0 ;; esac
  count_lookup || return 1
  while IFS= read -r ref; do
    case "$ref" in
      "refs/heads/$1") return 0 ;;
      refs/remotes/*) ref="${ref#refs/remotes/}"; [ -z "${2:-}" ] || [ "${ref#*/}" != "$1" ] || return 0 ;;
    esac
  done <<<"$(git -C "$SH_DIR" for-each-ref --format='%(refname)' "refs/heads/$1" "refs/remotes/*/$1" 2>/dev/null)"
  return 1
}

# check_switch <switch|checkout> <argument>...: note the new branch. A switch that git refuses
# (no such branch, or "-c" with an old name) changes nothing, so the old branch counts.
check_switch() {
  local sub="$1" new="" create=0 force=0 track=0 files=0 count=0 target="" rest
  shift
  [ -n "$SH_DIR" ] && [ "$SH_DEAD" -eq 0 ] || return 0
  while [ $# -gt 0 ]; do
    case "$1" in
      --) [ $# -lt 2 ] || files=1; break ;;
      --create=* | --orphan=*) create=1 new="${1#*=}" ;;
      --force-create=*) create=1 force=1 new="${1#*=}" ;;
      --create | --orphan) create=1 new="${2:-}"; [ $# -lt 2 ] || shift ;;
      --force-create) create=1 force=1 new="${2:-}"; [ $# -lt 2 ] || shift ;;
      --detach) return 0 ;;
      --track*) track=1 ;;
      --patch | --pathspec-from-file*) files=1 ;;
      --*) ;;
      -?*)
        rest="${1#-}"
        while [ -n "$rest" ]; do
          case "$sub:${rest:0:1}" in
            checkout:[bB] | switch:[cC])
              create=1 new="${rest:1}"
              case "$rest" in [BC]*) force=1 ;; esac
              if [ -z "$new" ]; then new="${2:-}"; [ $# -lt 2 ] || shift; fi
              break
              ;;
            *:d) return 0 ;;
            *:t) track=1 ;;
            checkout:p) files=1 ;;
          esac
          rest="${rest:1}"
        done
        ;;
      *)
        count=$((count + 1))
        [ -n "$target" ] || target="$1"
        ;;
    esac
    shift
  done
  if [ "$create" -eq 0 ]; then
    if [ "$files" -eq 1 ] || [ "$count" -gt 1 ]; then return 0; fi
    if [ "$track" -eq 1 ]; then create=1 new="${target#*/}"; fi
  fi
  if [ "$create" -eq 1 ]; then
    case "$new" in "" | *'$'*) set_branch "?"; return 0 ;; esac
    if [ "$force" -eq 0 ] && has_branch "$new"; then return 0; fi
    made="$made$new|"
    set_branch "$new"
    return 0
  fi
  case "$target" in
    "") [ "$more" -eq 0 ] || set_branch "?" ;;
    *'$'*) set_branch "?" ;;
    main | master) set_branch "$target" ;;
    - | @\{-*)
      find_branch
      if [ -n "$BRANCH" ] || ! count_lookup; then set_branch "?"; return 0; fi
      [ "$target" != - ] || target="@{-1}"
      target=$(git -C "$SH_DIR" rev-parse --abbrev-ref "$target" 2>/dev/null || true)
      [ -z "$target" ] || set_branch "$target"
      ;;
    *) if has_branch "$target" remote; then set_branch "$target"; fi ;;
  esac
}

# check_branch <argument>...: "git branch -f main" moves main. Also note a new branch.
check_branch() {
  local force=0 other=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=1 ;;
      --*) other=1 ;;
      -?*)
        case "$1" in *f*) force=1 ;; esac
        [ "$1" = -f ] || other=1
        ;;
      *) break ;;
    esac
    shift
  done
  case "$force:${1:-}" in 1:main | 1:master) ask_destructive ;; esac
  case "$other:${1:-}" in 1:* | 0: | *'$'*) ;; *) made="$made$1|" ;; esac
}

check_update_ref() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --stdin) ask_destructive; return 0 ;;
      -m) [ $# -lt 2 ] || shift ;;
      -*) ;;
      *) break ;;
    esac
    shift
  done
  case "${1:-}" in
    main | master | refs/heads/main | refs/heads/master) ask_destructive ;;
    HEAD) if [ -z "$SH_DIR" ] || on_protected; then ask_destructive; fi ;;
  esac
}

# check_git_config <argument>...: a command that writes or removes a setting. To read one is allowed.
check_git_config() {
  local key="" owner_key="" owner="" unset=0
  case "${1:-}" in
    set) shift ;;
    unset) shift; unset=1 ;;
    get | list | edit | remove-section | rename-section) return 0 ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --unset | --unset-all) unset=1 ;;
      --get* | --list | -l | --edit | -e | --remove-section | --rename-section) return 0 ;;
      -f | --file | --blob | --type | --default | --comment | --value) [ $# -lt 2 ] || shift ;;
      -*) ;;
      *) break ;;
    esac
    shift
  done
  [ $# -gt "$((1 - unset))" ] || return 0
  key="$1"
  shopt -s nocasematch
  case "$key" in
    core.hookspath) deny_config ;;
    alias.*) [ "$unset" -eq 1 ] || deny_config ;;
    user.email | author.email | committer.email) owner_key=OWNER_EMAIL ;;
    user.name | author.name | committer.name) owner_key=OWNER_NAME ;;
  esac
  shopt -u nocasematch
  [ -n "$owner_key" ] && [ "$unset" -eq 0 ] || return 0
  top_of "${SH_DIR:-$cwd}"
  [ -z "$TOP" ] || owner=$(owner_get "$TOP" "$owner_key")
  if [ -n "$owner" ] && [ "$2" != "$owner" ]; then deny_author; fi
}

# check_add <argument>...: a secret file must not go into a commit.
check_add() {
  local word
  for word in "$@"; do
    if is_secret_word "$word"; then deny_add; check_inputs git; return 0; fi
  done
  check_words git "$@"
}

check_git() {
  local author="$env_author" no_repo="$env_repo" SH_DIR="$SH_DIR" sub
  while [ $# -gt 0 ]; do
    case "$1" in
      -C)
        [ -z "${2:-}" ] || change_dir "$2"
        ;;
      -c | --config-env) check_config "${2:-}" ;;
      --config-env=*) check_config "${1#*=}" ;;
      --git-dir | --git-dir=* | --work-tree | --work-tree=*) no_repo=1 ;;
      -*) ;;
      *) break ;;
    esac
    case "$1" in
      -C | -c | --git-dir | --work-tree | --namespace | --config-env | --super-prefix | --attr-source)
        check_words git "${2:-}"
        [ $# -lt 2 ] || shift
        ;;
    esac
    shift
  done
  [ "$no_repo" -eq 0 ] || SH_DIR=""
  [ "$env_config" -eq 0 ] || deny_config
  sub="${1:-}"
  [ $# -eq 0 ] || shift
  case "$sub" in
    push) check_push "$@" ;;
    commit | commit-tree) check_commit "$@"; return 0 ;; # it also checks the words
    reset)
      local word
      for word in "$@"; do
        case "$word" in --ha*) ask_destructive ;; esac
      done
      ;;
    clean) ask_destructive ;;
    switch | checkout) check_switch "$sub" "$@" ;;
    branch) check_branch "$@" ;;
    update-ref) check_update_ref "$@" ;;
    config) check_git_config "$@" ;;
    add | stage) check_add "$@"; return 0 ;;
    rm)
      case " $* " in *" --cached "*) check_inputs git; return 0 ;; esac # it changes the index only
      ;;
    check-ignore) check_inputs git; return 0 ;; # it prints names, not content
    rev-parse)
      if [ "$SH_VALUE" = "?" ] && [ "$*" = --show-toplevel ] && [ -n "$SH_DIR" ]; then
        top_of "$SH_DIR"
        SH_VALUE="$TOP"
      fi
      ;;
    tag | notes | merge | stash)
      check_messages "$@"
      return 0
      ;;
  esac
  check_words git "$@"
}

# check_messages <argument>...: check the words, but not the text of -m or --message.
check_messages() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --message=*) ;;
      --message) [ $# -lt 2 ] || shift ;;
      --*) check_words git "$1" ;;
      -*m) [ $# -lt 2 ] || shift ;;
      *) check_words git "$1" ;;
    esac
    shift
  done
  check_inputs git
}

# known_target <commit|push>: succeed when the repo is known and not checked before.
# Each check starts git, so a line with very many different folders gets an ask.
targets_seen="|" targets=0
known_target() {
  BRANCH=""
  [ -z "$SH_DIR" ] || find_branch
  if [ -z "$SH_DIR" ] || [ "$BRANCH" = "?" ]; then
    deny 30 "Blocked: cannot check the target repo." "Run the command from inside the repo, without -C or --git-dir."
    return 1
  fi
  case "$targets_seen" in *"|$1 $BRANCH $SH_DIR|"*) return 1 ;; esac
  targets_seen="$targets_seen$1 $BRANCH $SH_DIR|"
  targets=$((targets + 1))
  [ "$targets" -le 20 ] || { ask_long; return 1; }
}

check_push() {
  local word positional=0 main=0 options=1
  [ "$env_skip" -eq 0 ] || deny_no_verify
  while [ $# -gt 0 ]; do
    word="$1"
    shift
    if [ "$options" -eq 1 ]; then
      case "$word" in
        --) options=0; continue ;;
        --no-veri*) deny_no_verify; continue ;;
        --forc* | --m* | --de* | --pru*) deny_force; continue ;;
        --push-option | --receive-pack | --exec) [ $# -eq 0 ] || shift; continue ;;
        --repo) continue ;;
        --*) continue ;;
        -?*)
          case "${word%%o*}" in *[fd]*) deny_force ;; esac
          case "$word" in *o) [ $# -eq 0 ] || shift ;; esac
          continue
          ;;
      esac
    fi
    positional=$((positional + 1))
    case "$word" in
      +*) deny 21 "Blocked: force push (+refspec)." "Never force push." ;;
      :*) deny_force ;;
    esac
    case "$word" in main | master | *[:/]main | *[:/]master) main=1 ;; esac
  done
  if known_target push && on_protected; then main=1; fi
  [ "$main" -eq 0 ] || deny 31 "Blocked: push to main." "Work only on a branch. Push the branch. Open a pull request."
  ask 81 "Agent wants to push or open a pull request. Approve?"
}

check_commit() {
  local rest repo owner_email cfg
  [ "$env_skip" -eq 0 ] || deny_no_verify
  while [ $# -gt 0 ]; do
    case "$1" in
      --) break ;;
      --no-veri*) deny_no_verify ;;
      --au*)
        author=1
        case "$1" in *=*) ;; *) [ $# -lt 2 ] || shift ;; esac
        ;;
      --message | --date | --reuse-message | --reedit-message | --fixup | --squash | --cleanup | --trailer) [ $# -lt 2 ] || shift ;;
      --message=* | --trailer=*) ;;
      --*) check_words git "$1" ;;
      -?*)
        rest="${1#-}"
        while [ -n "$rest" ]; do
          case "$rest" in
            n*) deny_no_verify ;;
            [mcCS] | [ut]) break ;;
            F) [ $# -lt 2 ] || { shift; check_words git "$1"; }; rest=""; break ;;
            F*) check_words git "${rest#F}"; rest=""; break ;;
            t*) check_words git "${rest#t}"; rest=""; break ;;
            [mcCSu]*) rest=""; break ;; # the value is in the same word
          esac
          rest="${rest:1}"
        done
        case "$rest" in
          [mcC]) [ $# -lt 2 ] || shift ;;
          t) [ $# -lt 2 ] || { shift; check_words git "$1"; } ;;
        esac
        ;;
      *) check_words git "$1" ;;
    esac
    shift
  done
  check_words git "$@"
  [ "$author" -eq 0 ] || deny_author
  known_target commit || return 0
  repo=$(git -C "$SH_DIR" rev-parse --show-toplevel 2>/dev/null || true)
  if on_protected; then
    deny 33 "Blocked: commit on main." "Never commit to main. Create a branch first, for example: $(branch_command "$repo")"
  fi
  if [ -n "$repo" ]; then
    owner_email=$(owner_get "$repo" OWNER_EMAIL)
    cfg=$(git -C "$SH_DIR" config user.email 2>/dev/null || true)
    if [ -n "$owner_email" ] && [ "$cfg" != "$owner_email" ]; then
      deny 35 "Blocked: git identity is not the repo owner." "Run: git config user.email $owner_email (and user.name from .harness/owner.env). Then commit again."
    fi
  fi
}

check_gh() {
  local first="" second="" value method="" fields=0 word
  check_inputs gh
  while [ $# -gt 0 ]; do
    value=""
    case "$1" in
      --method=*) method="${1#*=}" ;;
      --field=* | --raw-field=* | --input=*) fields=1 ;;
      -X?*) method="${1#-X}"; method="${method#=}" ;;
      -[fF]?*) [ "$first" != api ] || fields=1 ;;
      -X | --method) method="${2:-}" value=1 ;;
      -f | -F | --field | --raw-field | --input) fields=1 value=1 ;;
      -t | --title | -b | --body | -n | --notes) value=text ;;
      -R | --repo | -H | --header | -q | --jq | --template | -p | --preview | --hostname | --cache) value=1 ;;
      -*) ;;
      *)
        if [ -z "$first" ]; then first="$1"; elif [ -z "$second" ]; then second="$1"; fi
        ;;
    esac
    case "$1" in --title=* | --body=* | --notes=*) ;; *) check_words gh "$1" ;; esac
    if [ -n "$value" ] && [ $# -gt 1 ]; then
      shift
      [ "$value" = text ] || check_words gh "$1"
    fi
    shift
  done
  case "$first $second" in
    "pr merge") deny_merge ;;
    "repo delete") deny 23 "Blocked: repo delete." "Never delete a repository." ;;
    "pr create" | "pr new") ask 81 "Agent wants to push or open a pull request. Approve?" ;;
    "api "*)
      word="${second%%\?*}"
      word="${word%/}"
      case "$word" in */merge) deny_merge; return 0 ;; esac
      [ -n "$method" ] || [ "$fields" -eq 0 ] || method=POST
      shopt -s nocasematch
      case "$method" in put | post | patch | delete) ask 83 "Agent wants to change GitHub through the API. Approve?" ;; esac
      shopt -u nocasematch
      ;;
  esac
}

# propose-rule.sh pushes a branch, except with an option that only shows something.
check_propose() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --scope | --rule | --remove | --patch | --title | --slug | --body-file) [ $# -lt 2 ] || shift ;;
      --dry-run | --no-push | -h | --help) return 0 ;;
    esac
    shift
  done
  ask 80 "Agent wants to open a rule PR in jt-forge (new rule/* branch, push, gh pr create). Read the PR text first. Approve?"
}

# ---------- package managers (PACKAGE_MANAGER_JS / PACKAGE_MANAGER_PY in .harness/harness.env) ----------

check_manager() { # check_manager <program>
  case "$1" in
    npm | yarn | pnpm | bun | npx | pnpx | bunx)
      case "$pm_js:$1" in :* | npm:npx | pnpm:pnpx | bun:bunx | "$1:$1") return 0 ;; esac
      deny 60 "Blocked: use $pm_js, not $1." "This repo uses $pm_js. Run the same command with $pm_js."
      ;;
    *)
      case "$pm_py:$1" in :* | pip:pip3 | "$1:$1") return 0 ;; esac
      deny 61 "Blocked: use $pm_py, not $1." "This repo uses $pm_py for Python packages. Run the same command with $pm_py."
      ;;
  esac
}

# ---------- rm ----------

# Delete with trash, not rm. Recursive rm is allowed only for folders that a command rebuilds.
check_rm() {
  local word recursive=0 options=1 targets=0 other=0
  for word in "$@"; do
    if [ "$options" -eq 1 ]; then
      case "$word" in
        --) options=0; continue ;;
        --r*) recursive=1; continue ;;
        --*) continue ;;
        -*) case "$word" in *[rR]*) recursive=1 ;; esac; continue ;;
      esac
    fi
    targets=$((targets + 1))
    word="${word%/}"
    case "${word##*/}" in
      node_modules | dist | build | .expo | .next | .turbo | coverage | __pycache__ | .pytest_cache | .cache) ;;
      *) other=1 ;;
    esac
    case "$word" in /* | '~'* | .. | *'..'/* | *'*'*) other=1 ;; esac
  done
  if [ "$recursive" -eq 0 ]; then
    ask_rm
  elif [ "$targets" -eq 0 ] || [ "$other" -eq 1 ] || [ "$more" -eq 1 ]; then
    deny_rm
  fi
}

# ---------- secret files ----------

# A fast first look at the text of many words: a part of a secret name, or a pattern.
may_be_secret='[.]([eE][nN][vV]|[pP][eE][mM8]|[pP]8|[pP]12|[kK][eE][yY]|[jJ][kK][sS]|[mM][oO][bB]|[sS][sS][hH]|[aA][wW][sS]|[gG][nN][uU])|[iI][dD]_|[cCsS][rReE][eEcC][dDrR][eE][nNtT]|[][*?{\\(]'

# is_secret_word <word>: succeed when the word names a secret file: a path, HEAD:.env, @.env, if=.env.
is_secret_word() {
  [[ "$1" =~ $may_be_secret ]] || return 1
  if secret_entry "$1"; then return 0; fi
  case "$1" in *[:=@]*) secret_entry "${1##*[:=@]}" ;; *) return 1 ;; esac
}

check_inputs() { # check_inputs <program>: the files of "< file"
  [ "${#SH_IN[@]}" -eq 0 ] || check_words "$1" "${SH_IN[@]}"
}

# check_words <program> <word>...: deny when a word names a secret file.
check_words() {
  local name="$1" word pattern=0 letters="" script="" files="" code="" words
  shift
  # These programs do not print the content of a file.
  case "$name" in ls | test | '[' | '[[' | touch | mkdir | chmod | chown | stat | rm | unlink | trash | echo | printf)
    case " $* " in *" --no-verify "*) for word in "$@"; do [ "$word" != --no-verify ] || deny_no_verify; done ;; esac
    return 0
    ;;
  esac
  if [ "${#SH_IN[@]}" -gt 0 ]; then
    for word in "${SH_IN[@]}"; do
      if is_secret_word "$word"; then deny_secret; fi
    done
  fi
  case "$*" in
    *--no-verify*) ;;
    *) [[ "$*" =~ $may_be_secret ]] || return 0 ;;
  esac
  # The first word of these programs is a pattern or a script. letters: options with a value.
  # script: options with a pattern as the value. files: options with a file as the value.
  case "$name" in
    grep | egrep | fgrep | rg | ag) pattern=1 letters=ABCmdDjMtT script=e files=f ;;
    sed) pattern=1 letters=l script=e files=f ;;
    awk) pattern=1 letters=Fv files=f ;;
    jq) pattern=1 files=f ;;
    *)
      # The value of --env-file goes to the program that runs. Not for programs that print files.
      case "$name" in
        cat | tac | head | tail | less | more | bat | nl | od | xxd | hexdump | strings | base64 | sort | uniq | cut | paste | tee | cp | mv | dd | tar | zip | diff | cmp | curl | source | .) ;;
        *) code=allow ;;
      esac
      words=("$@")
      set -- # each function call copies the arguments of its caller. Thousands of words make that slow.
      for word in "${words[@]}"; do
        [ "$word" != --no-verify ] || deny_no_verify
        case "$code:$word" in
          skip:*) code=allow; continue ;;
          allow:--env-file) code=skip; continue ;;
          allow:--env-file=*) continue ;;
        esac
        if is_secret_word "$word"; then deny_secret; fi
      done
      return 0
      ;;
  esac
  while [ $# -gt 0 ]; do
    word="$1"
    shift
    [ "$word" != --no-verify ] || deny_no_verify
    if [ "$pattern" -ge 1 ]; then # always: the options and the pattern
      case "$word" in
        --regexp=* | --expression=*) pattern=2; continue ;;
        --file=* | --from-file=*) pattern=2 ;;
        --regexp | --expression) pattern=2; [ $# -eq 0 ] || shift; continue ;;
        --file | --from-file) pattern=2; continue ;;
        --arg | --argjson) [ $# -lt 2 ] || shift 2; continue ;;
        --) if [ "$pattern" -eq 1 ] && [ $# -gt 0 ]; then shift; fi; pattern=2; continue ;;
        --*) ;;
        -?*)
          code="${word#-}"
          while [ -n "$code" ]; do
            case "$script" in *"${code:0:1}"*) pattern=2; [ "${#code}" -gt 1 ] || [ $# -eq 0 ] || shift; break ;; esac
            case "$files" in *"${code:0:1}"*) pattern=2; word="${code:1}"; break ;; esac
            case "$letters" in *"${code:0:1}"*) [ "${#code}" -gt 1 ] || [ $# -eq 0 ] || shift; break ;; esac
            code="${code:1}"
          done
          ;;
        "") continue ;; # sed -i ''
        *) if [ "$pattern" -eq 1 ]; then pattern=2; continue; fi ;;
      esac
    fi
    if is_secret_word "$word"; then deny_secret; fi
  done
}

# ---------- start ----------

if [ "${#cmd}" -gt 20000 ]; then
  ask_long
else
  SH_DIR="$cwd"
  sh_text "$cmd"
fi
answer
