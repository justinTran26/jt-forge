#!/usr/bin/env bash
# jt-forge guard hook for beforeShellExecution.
# Input  (stdin JSON): {"command": "...", "cwd": "...", "sandbox": false}
# Output (stdout JSON): {"permission": "allow|deny|ask", "user_message": "...", "agent_message": "..."}
# Source: https://docs.grok.com/build/agents-window/hooks (beforeShellExecution)
# Needs: jq, git. Policy file (optional): <repo>/.cursor/harness.env
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

read_input
cmd=$(jqr '.command // ""')
cwd=$(jqr '.cwd // ""')
{ [ -n "$cwd" ] && [ -d "$cwd" ]; } || cwd=$(project_dir)
top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)

reply() { # reply <permission> <user message> <agent message>
  jq -n --arg p "$1" --arg u "$2" --arg a "$3" \
    '{permission:$p, user_message:$u, agent_message:$a}'
  exit 0
}
deny() {
  [ -z "$top" ] || log_event "$top" guard-shell "$1" "Command: $cmd"
  reply deny "$1" "$2"
}
ask() { reply ask "$1" "Wait for the user to approve. Do not retry in another form."; }
has() { [[ "$cmd" =~ $1 ]]; }
policy() { [ -n "$top" ] && env_get "$top/.cursor/harness.env" "$1" "" || true; }

# 1. Never skip hooks.
if has '(^|[[:space:]])--no-verify([[:space:]]|$)'; then
  deny "Blocked: --no-verify." "Do not skip hooks. Fix the failing check."
fi

# 2. Never rewrite or delete remote history. Never merge from the agent.
if has 'git[[:space:]]+push' && has '(^|[[:space:]])(-f|--force[a-z-]*(=[^[:space:]]*)?|--mirror|--delete|-d)([[:space:]]|$)'; then
  deny "Blocked: force push or remote delete." "Never force push or delete remote branches."
fi
if has 'git[[:space:]]+push[^|;&]*[[:space:]]\+[^[:space:]]+'; then
  deny "Blocked: force push (+refspec)." "Never force push."
fi
if has 'gh[[:space:]]+pr[[:space:]]+merge'; then
  deny "Blocked: merge." "Only the user merges pull requests."
fi
if has 'gh[[:space:]]+repo[[:space:]]+delete'; then
  deny "Blocked: repo delete." "Never delete a repository."
fi

# 3. Work only on branches. Never commit or push to main.
if has 'git[[:space:]]+push'; then
  if has '[[:space:]:/](main|master)([[:space:]]|$)' || is_protected_branch "$cwd"; then
    deny "Blocked: push to main." "Work only on a branch. Push the branch. Open a pull request."
  fi
fi
if has 'git[[:space:]]+commit'; then
  if is_protected_branch "$cwd"; then
    deny "Blocked: commit on main." "Never commit to main. Create a branch first, for example: git switch -c cursor/<topic>"
  fi
  # 4. Commit only as the repo owner.
  if has '(^|[[:space:]])--author([=[:space:]])|GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)='; then
    deny "Blocked: custom commit author." "Do not set an author. Use the git identity that is configured in this repo."
  fi
  if [ -n "$top" ]; then
    owner_email=$(env_get "$top/.cursor/owner.env" OWNER_EMAIL "")
    cfg=$(git -C "$cwd" config user.email 2>/dev/null || true)
    if [ -n "$owner_email" ] && [ "$cfg" != "$owner_email" ]; then
      deny "Blocked: git identity is not the repo owner." "Run: git config user.email $owner_email (and user.name from .cursor/owner.env). Then commit again."
    fi
  fi
fi

# 5. Never read secret files through the shell (the file-read hook covers the editor tools).
scrub="$cmd"
for ex in .env.example .env.sample .env.template; do scrub="${scrub//$ex/}"; done
reader_re='(^|[^A-Za-z0-9_./-])(cat|less|more|head|tail|bat|nl|tac|sed|awk|grep|egrep|rg|cp|source|base64|xxd|strings|curl|scp)[[:space:]]'
secret_re='(^|[[:space:]"'"'"'/=])\.env($|[^A-Za-z0-9_])|id_rsa|\.pem([[:space:]"'"'"']|$)|\.p8([[:space:]"'"'"']|$)|\.p12([[:space:]"'"'"']|$)|\.jks([[:space:]"'"'"']|$)|\.mobileprovision|credentials\.json'
if [[ "$scrub" =~ $reader_re ]] && [[ "$scrub" =~ $secret_re ]]; then
  deny "Blocked: reading a secret file." "Do not read secret files. Use the name of the environment variable. Ask the user if you need a value."
fi
if has '(^|[;&|(][[:space:]]*)(printenv|env)([[:space:]]*($|[;&|]))'; then
  ask "This prints every environment variable. It can show secrets. Approve?"
fi

# 6. Package manager policy (set PACKAGE_MANAGER_JS / PACKAGE_MANAGER_PY in .cursor/harness.env).
pm_js=$(policy PACKAGE_MANAGER_JS)
if [ -n "$pm_js" ]; then
  for other in npm yarn pnpm bun npx pnpx bunx; do
    case "$pm_js:$other" in npm:npx | pnpm:pnpx | bun:bunx) continue ;; esac
    [ "$other" = "$pm_js" ] && continue
    if has "(^|[;&|(][[:space:]]*)$other([[:space:]]|$)"; then
      deny "Blocked: use $pm_js, not $other." "This repo uses $pm_js. Run the same command with $pm_js."
    fi
  done
fi
pm_py=$(policy PACKAGE_MANAGER_PY)
if [ -n "$pm_py" ]; then
  for other in pip pip3 pipx poetry uv; do
    [ "$other" = "$pm_py" ] && continue
    [ "$pm_py" = "pip" ] && [ "$other" = "pip3" ] && continue
    if has "(^|[;&|(][[:space:]]*)$other([[:space:]]|$)" || { [ "$other" = "pip" ] && has 'python3?[[:space:]]+-m[[:space:]]+pip'; }; then
      deny "Blocked: use $pm_py, not $other." "This repo uses $pm_py for Python packages. Run the same command with $pm_py."
    fi
  done
fi

# 7. Delete with trash, not rm. Recursive rm is allowed only for folders that a command rebuilds.
rm_re='(^|[;&|(][[:space:]]*)(sudo[[:space:]]+)?rm([[:space:]]+[^;&|]*)?($|[;&|])'
if [[ "$cmd" =~ $rm_re ]]; then
  args="${BASH_REMATCH[3]}"
  if [[ "$args" =~ (^|[[:space:]])(-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)([[:space:]]|$) ]]; then
    all_rebuildable=1
    targets=0
    set -f
    for tok in $args; do
      case "$tok" in -*) continue ;; esac
      targets=$((targets + 1))
      tok="${tok%/}"
      case "${tok##*/}" in
        node_modules | dist | build | .expo | .next | .turbo | coverage | __pycache__ | .pytest_cache | .cache) ;;
        *) all_rebuildable=0 ;;
      esac
      case "$tok" in /* | ~* | .. | *'..'/* | *'*'*) all_rebuildable=0 ;; esac
    done
    set +f
    if [ "$targets" -eq 0 ] || [ "$all_rebuildable" -eq 0 ]; then
      if [ -n "$top" ] && [ -x "$top/scripts/trash" ]; then
        how="./scripts/trash <path>"
      else
        how="trash <path> (global/bin/trash from jt-forge)"
      fi
      deny "Blocked: recursive rm. Use trash." "Do not use rm -r. Move the path to the trash instead: $how. Only folders that a command rebuilds (node_modules, dist, build, .expo, coverage) can be removed with rm -r."
    fi
  else
    ask "Agent wants to delete a file with rm. Approve? (Better: trash <path>.)"
  fi
fi

# propose_is_safe: succeed only when cmd is a single simple propose-rule.sh command
# with an unquoted --dry-run, --no-push, -h, or --help flag (never inside --rule/--title/etc.).
propose_is_safe() {
  local tokens=() tok="" has_tok=0 state="normal" i=0 len=${#cmd} ch nxt exe safe=0 arg
  while [ "$i" -lt "$len" ]; do
    ch="${cmd:$i:1}"
    case "$state" in
      normal)
        case "$ch" in
          ' ' | $'\t')
            if [ "$has_tok" -eq 1 ]; then tokens+=("$tok"); tok=""; has_tok=0; fi
            ;;
          ';' | '&' | '|' | '<' | '>' | '(' | ')' | '`' | $'\n' | $'\r')
            return 1
            ;;
          '#')
            [ "$has_tok" -eq 0 ] && return 1
            tok="${tok}${ch}"
            ;;
          '$')
            nxt="${cmd:$((i + 1)):1}"
            [ "$nxt" = "(" ] && return 1
            tok="${tok}${ch}"; has_tok=1
            ;;
          "'")
            state="squote"; has_tok=1
            ;;
          '"')
            state="dquote"; has_tok=1
            ;;
          \\)
            i=$((i + 1))
            [ "$i" -lt "$len" ] || return 1
            tok="${tok}${cmd:$i:1}"; has_tok=1
            ;;
          *)
            tok="${tok}${ch}"; has_tok=1
            ;;
        esac
        ;;
      squote)
        if [ "$ch" = "'" ]; then state="normal"
        else tok="${tok}${ch}"
        fi
        ;;
      dquote)
        case "$ch" in
          '"') state="normal" ;;
          '`') return 1 ;;
          '$')
            nxt="${cmd:$((i + 1)):1}"
            [ "$nxt" = "(" ] && return 1
            tok="${tok}${ch}"
            ;;
          \\)
            i=$((i + 1))
            [ "$i" -lt "$len" ] || return 1
            nxt="${cmd:$i:1}"
            case "$nxt" in '"' | \\ | '$' | '`') tok="${tok}${nxt}" ;; *) tok="${tok}\\${nxt}" ;; esac
            ;;
          *) tok="${tok}${ch}" ;;
        esac
        ;;
    esac
    i=$((i + 1))
  done
  [ "$state" = "normal" ] || return 1
  [ "$has_tok" -eq 0 ] || tokens+=("$tok")
  i=0
  while [ "$i" -lt "${#tokens[@]}" ] && [[ "${tokens[$i]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
    i=$((i + 1))
  done
  [ "$i" -lt "${#tokens[@]}" ] || return 1
  exe="${tokens[$i]}"
  case "$exe" in
    bash | sh | /bin/bash | /bin/sh)
      i=$((i + 1))
      [ "$i" -lt "${#tokens[@]}" ] || return 1
      exe="${tokens[$i]}"
      ;;
  esac
  case "$exe" in
    propose-rule.sh | */propose-rule.sh) ;;
    *) return 1 ;;
  esac
  i=$((i + 1))
  while [ "$i" -lt "${#tokens[@]}" ]; do
    arg="${tokens[$i]}"
    case "$arg" in
      --scope | --rule | --remove | --patch | --title | --slug | --body-file)
        i=$((i + 2))
        continue
        ;;
      --dry-run | --no-push | -h | --help)
        safe=1
        ;;
    esac
    i=$((i + 1))
  done
  [ "$safe" -eq 1 ]
}

# 8. Ask before anything that leaves the machine or destroys work.
if has 'propose-rule\.sh' && ! propose_is_safe; then
  ask "Agent wants to open a rule PR in jt-forge (new rule/* branch, push, gh pr create). Read the PR text first. Approve?"
fi
if has 'git[[:space:]]+push' || has 'gh[[:space:]]+pr[[:space:]]+create'; then
  ask "Agent wants to push or open a pull request. Approve?"
fi
if has 'git[[:space:]]+reset[[:space:]]+--hard' || has 'git[[:space:]]+clean'; then
  ask "Destructive command. Approve?"
fi

reply allow "" ""
