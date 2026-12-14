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
t ask  "$tmp/feat" "rm -rf build"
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
out=$(printf 'not json' | "$guard" | jq -r '.permission')
check "malformed input -> allow" "allow" "$out"

# Output shape: all three keys exist.
keys=$(printf '%s' '{"command":"git push --force","cwd":"."}' | "$guard" | jq -r 'keys | join(",")')
check "output keys" "agent_message,permission,user_message" "$keys"

# The stop hook: no changes -> {}. Failing verify -> followup_message.
mkdir -p "$tmp/feat/scripts"
printf '#!/usr/bin/env bash\necho BROKEN CHECK\nexit 1\n' >"$tmp/feat/scripts/verify"
chmod +x "$tmp/feat/scripts/verify"
stop="$root/global/hooks/stop-verify.sh"
out=$(cd "$tmp/feat" && printf '{"status":"completed","loop_count":0}' | "$stop")
check "stop hook: untracked change + failing verify -> followup" "yes" "$(printf '%s' "$out" | jq -r 'if (.followup_message // "") | test("BROKEN CHECK") then "yes" else "no" end')"
printf '#!/usr/bin/env bash\nexit 0\n' >"$tmp/feat/scripts/verify"
out=$(cd "$tmp/feat" && printf '{"status":"completed","loop_count":0}' | "$stop")
check "stop hook: passing verify -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"
out=$(cd "$tmp/feat" && printf '{"status":"aborted"}' | "$stop")
check "stop hook: aborted -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"

finish
