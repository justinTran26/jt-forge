#!/usr/bin/env bash
# jt-forge guard hook for beforeShellExecution.
# Input  (stdin JSON): {"command": "...", "cwd": "...", "sandbox": false}
# Output (stdout JSON): {"permission": "allow|deny|ask", "user_message": "...", "agent_message": "..."}
# Source: https://docs.grok.com/build/agents-window/hooks (beforeShellExecution)
# Needs: jq, git.
set -u

input=$(cat)
cmd=$(printf '%s' "$input" | jq -r '.command // ""' 2>/dev/null) || cmd=""
cwd=$(printf '%s' "$input" | jq -r '.cwd // ""' 2>/dev/null) || cwd=""
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd="."

reply() { # reply <permission> <user message> <agent message>
  jq -n --arg p "$1" --arg u "$2" --arg a "$3" \
    '{permission:$p, user_message:$u, agent_message:$a}'
  exit 0
}
deny() { reply deny "$1" "$2"; }
ask() { reply ask "$1" "Wait for the user to approve. Do not retry in another form."; }

has() { [[ "$cmd" =~ $1 ]]; }

current_branch() { git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null || true; }
on_protected_branch() {
  case "$(current_branch)" in main | master) return 0 ;; *) return 1 ;; esac
}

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
  if has '[[:space:]:/](main|master)([[:space:]]|$)' || on_protected_branch; then
    deny "Blocked: push to main." "Work only on a branch. Push the branch. Open a pull request."
  fi
fi
if has 'git[[:space:]]+commit'; then
  if on_protected_branch; then
    deny "Blocked: commit on main." "Never commit to main. Create a branch first, for example: git switch -c cursor/<topic>"
  fi
  # 4. Commit only as the repo owner.
  if has '(^|[[:space:]])--author([=[:space:]])|GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)='; then
    deny "Blocked: custom commit author." "Do not set an author. Use the git identity that is configured in this repo."
  fi
  top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)
  if [ -n "$top" ] && [ -f "$top/.cursor/owner.env" ]; then
    OWNER_EMAIL=""
    # shellcheck disable=SC1091
    . "$top/.cursor/owner.env"
    cfg=$(git -C "$cwd" config user.email 2>/dev/null || true)
    if [ -n "$OWNER_EMAIL" ] && [ "$cfg" != "$OWNER_EMAIL" ]; then
      deny "Blocked: git identity is not the repo owner." "Run: git config user.email $OWNER_EMAIL (and user.name from .cursor/owner.env). Then commit again."
    fi
  fi
fi

# 5. Ask before anything that leaves the machine or destroys work.
if has 'git[[:space:]]+push' || has 'gh[[:space:]]+pr[[:space:]]+create'; then
  ask "Agent wants to push or open a pull request. Approve?"
fi
if has 'git[[:space:]]+reset[[:space:]]+--hard' || has 'git[[:space:]]+clean' || has 'rm[[:space:]]+-[a-zA-Z]*r[a-zA-Z]*f|rm[[:space:]]+-[a-zA-Z]*f[a-zA-Z]*r'; then
  ask "Destructive command. Approve?"
fi

reply allow "" ""
