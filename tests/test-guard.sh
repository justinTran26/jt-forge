#!/usr/bin/env bash
# Simulate the guard hook with sample inputs.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
guard="$root/global/hooks/guard-shell.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
owner_email="owner@example.com"

mkrepo() { # mkrepo <dir> <branch> <config-email>
  git init -q -b "$2" "$1"
  git -C "$1" config user.name "Owner"
  git -C "$1" config user.email "$3"
  git -C "$1" commit -q --allow-empty -m init
  mkdir -p "$1/.cursor"
  printf 'OWNER_NAME="Owner"\nOWNER_EMAIL="%s"\n' "$owner_email" >"$1/.cursor/owner.env"
}
mkrepo "$tmp/feat" "cursor/topic" "$owner_email"
mkrepo "$tmp/main" "main" "$owner_email"
mkrepo "$tmp/badid" "cursor/topic" "someone@else.com"
mkrepo "$tmp/pm" "cursor/topic" "$owner_email"
printf 'PACKAGE_MANAGER_JS=npm
PACKAGE_MANAGER_PY=uv
' >"$tmp/pm/.cursor/harness.env"

decide() { # decide <cwd> <command>  -> prints permission
  jq -n --arg c "$2" --arg d "$1" '{command:$c, cwd:$d, sandbox:false}' | "$guard" | jq -r '.permission'
}
matcher=$(jq -r '.hooks.beforeShellExecution[0].matcher' "$root/global/hooks.json")

t() { # t <expected> <cwd> <command>
  check "$1: $3 [$(basename "$2")]" "$1" "$(decide "$2" "$3")"
  if [ "$1" != "allow" ] && ! printf '%s' "$3" | grep -Eq "$matcher"; then
    check "matcher fires for: $3" "yes" "no"
  fi
}

# push
t ask  "$tmp/feat" "git push"
t ask  "$tmp/feat" "git push origin cursor/topic"
t ask  "$tmp/feat" "git push -u origin cursor/topic"
t ask  "$tmp/feat" "git push origin feature/main-thing"
t deny "$tmp/feat" "git push --force origin cursor/topic"
t deny "$tmp/feat" "git push -f"
t deny "$tmp/feat" "git push --force-with-lease"
t deny "$tmp/feat" "git push origin +cursor/topic"
t deny "$tmp/feat" "git push --delete origin cursor/topic"
t deny "$tmp/feat" "git push origin main"
t deny "$tmp/feat" "git push origin HEAD:main"
t deny "$tmp/main" "git push"
# gh
t deny "$tmp/feat" "gh pr merge 5 --squash"
t ask  "$tmp/feat" "gh pr create --title x"
t deny "$tmp/feat" "gh repo delete someone/repo --yes"
# hooks
t deny "$tmp/feat" "git commit -m x --no-verify"
t deny "$tmp/feat" "git push --no-verify"
# commit
t allow "$tmp/feat" "git commit -m 'work'"
t deny  "$tmp/main" "git commit -m 'work'"
t deny  "$tmp/badid" "git commit -m 'work'"
t deny  "$tmp/feat" "git commit --author='X <x@y.z>' -m work"
t deny  "$tmp/feat" "GIT_AUTHOR_EMAIL=x@y.z git commit -m work"
# destructive
# rm: recursive rm only for rebuildable folders. Else use trash.
t allow "$tmp/feat" "rm -rf node_modules"
t allow "$tmp/feat" "rm -rf node_modules dist"
t allow "$tmp/feat" "rm -rf ./build/"
t allow "$tmp/feat" "cd app && rm -rf .expo"
t deny  "$tmp/feat" "rm -rf src"
t deny  "$tmp/feat" "rm -rf /"
t deny  "$tmp/feat" "rm -rf ~/projects"
t deny  "$tmp/feat" "rm -rf ../other"
t deny  "$tmp/feat" "rm -rf build/../src"
t deny  "$tmp/feat" "rm -rf *"
t deny  "$tmp/feat" "rm -rf"
t deny  "$tmp/feat" "cd x && rm -rf docs"
t deny  "$tmp/feat" "sudo rm -rf build/../foo"
t deny  "$tmp/feat" "rm -r src"
t deny  "$tmp/feat" "rm --recursive src"
t ask   "$tmp/feat" "rm notes.txt"
t ask   "$tmp/feat" "rm -f a.txt"
t allow "$tmp/feat" "git rm -r --cached src"
t allow "$tmp/feat" "echo rm -rf src"
t allow "$tmp/feat" "./scripts/trash build"
# secrets in the shell
t deny  "$tmp/feat" "cat .env"
t deny  "$tmp/feat" "cat .env.local"
t deny  "$tmp/feat" "grep KEY apps/api/.env"
t deny  "$tmp/feat" "cat ~/.ssh/id_rsa"
t deny  "$tmp/feat" "head -c 100 certs/key.pem"
t deny  "$tmp/feat" "cp .env /tmp/x"
t deny  "$tmp/feat" "cat creds/credentials.json"
t allow "$tmp/feat" "cat .env.example"
t allow "$tmp/feat" "grep -r process.env src"
t allow "$tmp/feat" "cat README.md"
t allow "$tmp/feat" "ls -la .env"
t allow "$tmp/feat" "env FOO=1 npm test"
t ask   "$tmp/feat" "printenv"
t ask   "$tmp/feat" "env"
t ask   "$tmp/feat" "printenv && ls"
# package manager policy (repo "pm" has PACKAGE_MANAGER_JS=npm and PACKAGE_MANAGER_PY=uv)
t deny  "$tmp/pm" "yarn add left-pad"
t deny  "$tmp/pm" "pnpm install"
t deny  "$tmp/pm" "bun add x"
t deny  "$tmp/pm" "cd app && yarn install"
t deny  "$tmp/pm" "pip install requests"
t deny  "$tmp/pm" "pip3 install requests"
t deny  "$tmp/pm" "poetry add requests"
t deny  "$tmp/pm" "python -m pip install requests"
t allow "$tmp/pm" "npm install"
t allow "$tmp/pm" "npx expo start"
t allow "$tmp/pm" "uv add requests"
t allow "$tmp/pm" "uv run pytest"
t allow "$tmp/pm" "python3 -m pytest"
t allow "$tmp/pm" "git commit -m 'switch from yarn to npm'"
t allow "$tmp/feat" "yarn add left-pad"
t allow "$tmp/feat" "pip install requests"
t ask  "$tmp/feat" "git reset --hard HEAD~1"
t ask  "$tmp/feat" "git clean -fd"
# normal
t allow "$tmp/feat" "ls -la"
t allow "$tmp/feat" "npm test"
t allow "$tmp/feat" "git status"
t allow "$tmp/feat" "git diff HEAD"
t allow "$tmp/feat" "git log --oneline"
t allow "$tmp/main" "git status"
t allow "/nonexistent" "ls"

# Bad input must not crash the hook. Empty command means allow.
out=$(cd "$tmp" && printf 'not json' | "$guard" | jq -r '.permission')
check "malformed input -> allow" "allow" "$out"

# Output shape: all three keys exist.
keys=$(cd "$tmp" && printf '%s' '{"command":"git push --force","cwd":"."}' | "$guard" | jq -r 'keys | join(",")')
check "output keys" "agent_message,permission,user_message" "$keys"

# The stop hook: no changes -> {}. Failing verify -> followup_message.
mkdir -p "$tmp/feat/scripts"
printf '#!/usr/bin/env bash\necho BROKEN CHECK\nexit 1\n' >"$tmp/feat/scripts/verify"
chmod +x "$tmp/feat/scripts/verify"
stop="$root/global/hooks/stop-verify.sh"
rm -f "$tmp/feat/.git/jt-forge-events" # the guard denies above logged events (compound step)
out=$(cd "$tmp/feat" && printf '{"status":"completed","loop_count":0}' | CURSOR_PROJECT_DIR="" "$stop")
check "stop hook: untracked change + failing verify -> followup" "yes" "$(printf '%s' "$out" | jq -r 'if (.followup_message // "") | test("BROKEN CHECK") then "yes" else "no" end')"
printf '#!/usr/bin/env bash\nexit 0\n' >"$tmp/feat/scripts/verify"
out=$(cd "$tmp/feat" && printf '{"status":"completed","loop_count":1}' | "$stop")
check "stop hook: passing verify -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"
out=$(cd "$tmp/feat" && printf '{"status":"aborted"}' | "$stop")
check "stop hook: aborted -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"

finish
