#!/usr/bin/env bash
# Tests for the hooks: guard-read, stop-verify, pre-compact-wip, session-start, and _lib.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
hooks="$root/global/hooks"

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
commits() { git -C "$1" rev-list --count HEAD; }

# ---------- guard-read ----------
gr="$hooks/guard-read.sh"
rd() { jq -n --arg f "$2" '{file_path:$f, content:""}' | CURSOR_PROJECT_DIR="$tmp" "$gr" | jq -r '.permission'; }
check "read .env -> deny" deny "$(rd x /repo/.env)"
check "read .env.local -> deny" deny "$(rd x /repo/apps/api/.env.local)"
check "read .env.example -> allow" allow "$(rd x /repo/.env.example)"
check "read key.pem -> deny" deny "$(rd x /repo/certs/key.pem)"
check "read id_rsa -> deny" deny "$(rd x /home/u/.ssh/id_rsa)"
check "read credentials.json -> deny" deny "$(rd x /repo/credentials.json)"
check "read AuthKey.p8 -> deny" deny "$(rd x /repo/AuthKey_ABC.p8)"
check "read README.md -> allow" allow "$(rd x /repo/README.md)"
check "read environment.ts -> allow" allow "$(rd x /repo/src/environment.ts)"
check "read malformed input -> allow" allow "$(printf 'nope' | CURSOR_PROJECT_DIR="$tmp" "$gr" | jq -r '.permission')"

# ---------- project dir (the global stop hook runs in ~/.cursor) ----------
mkrepo "$tmp/feat" "cursor/topic" "$owner_email"
mkdir -p "$tmp/feat/scripts" "$tmp/elsewhere"
printf '#!/usr/bin/env bash\necho BROKEN CHECK\nexit 1\n' >"$tmp/feat/scripts/verify"
chmod +x "$tmp/feat/scripts/verify"
stop="$hooks/stop-verify.sh"
out=$(cd "$tmp/elsewhere" && printf '{"status":"completed","loop_count":0}' | CURSOR_PROJECT_DIR="$tmp/feat" "$stop")
check "stop: project dir from CURSOR_PROJECT_DIR" yes "$(printf '%s' "$out" | jq -r 'if (.followup_message // "") | test("BROKEN CHECK") then "yes" else "no" end')"
out=$(cd "$tmp/elsewhere" && printf '{"status":"completed","loop_count":0,"workspace_roots":["%s"]}' "$tmp/feat" | CURSOR_PROJECT_DIR="" "$stop")
check "stop: project dir from workspace_roots" yes "$(printf '%s' "$out" | jq -r 'if (.followup_message // "") | test("BROKEN CHECK") then "yes" else "no" end')"

# ---------- stop: commit nudge ----------
printf '#!/usr/bin/env bash\nexit 0\n' >"$tmp/feat/scripts/verify"
stopi() { (cd "$tmp/elsewhere" && printf '{"status":"completed","loop_count":%s}' "$2" | CURSOR_PROJECT_DIR="$1" "$stop" | jq -r '.followup_message // "none"'); }
check "nudge: dirty + verify ok + loop 0 -> asks to commit" yes "$(stopi "$tmp/feat" 0 | grep -q 'Commit them' && echo yes || echo no)"
check "nudge: names the branch" yes "$(stopi "$tmp/feat" 0 | grep -q 'cursor/topic' && echo yes || echo no)"
check "nudge: loop 1 -> none" none "$(stopi "$tmp/feat" 1)"
printf 'COMMIT_NUDGE=0\n' >"$tmp/feat/.cursor/harness.env"
check "nudge: COMMIT_NUDGE=0 -> none" none "$(stopi "$tmp/feat" 0)"
rm "$tmp/feat/.cursor/harness.env"
mkrepo "$tmp/main" "main" "$owner_email"
echo x >"$tmp/main/file.txt"
check "nudge: main branch -> none" none "$(stopi "$tmp/main" 0)"
git -C "$tmp/feat" add -A
git -C "$tmp/feat" commit -q -m "save"
check "nudge: clean tree -> none" none "$(stopi "$tmp/feat" 0)"

# ---------- pre-compact-wip ----------
pc="$hooks/pre-compact-wip.sh"
runpc() { (cd "$tmp/elsewhere" && printf '{"trigger":"auto","context_usage_percent":90}' | CURSOR_PROJECT_DIR="$1" "$pc"); }

echo change >"$tmp/feat/work.txt"
before=$(commits "$tmp/feat")
out=$(runpc "$tmp/feat")
check "precompact: commit made" "$((before + 1))" "$(commits "$tmp/feat")"
check "precompact: message mentions branch" yes "$(printf '%s' "$out" | jq -r 'if (.user_message // "") | test("cursor/topic") then "yes" else "no" end')"
check "precompact: author is owner" "$owner_email" "$(git -C "$tmp/feat" log -1 --format=%ae)"
check "precompact: tree clean after" "" "$(git -C "$tmp/feat" status --porcelain)"
out=$(runpc "$tmp/feat")
check "precompact: clean tree -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"
check "precompact: clean tree -> no commit" "$((before + 1))" "$(commits "$tmp/feat")"

before=$(commits "$tmp/main")
runpc "$tmp/main" >/dev/null
check "precompact: main branch -> no commit" "$before" "$(commits "$tmp/main")"

mkrepo "$tmp/badid" "cursor/topic" "someone@else.com"
echo x >"$tmp/badid/f.txt"
before=$(commits "$tmp/badid")
runpc "$tmp/badid" >/dev/null
check "precompact: wrong identity -> no commit" "$before" "$(commits "$tmp/badid")"

echo more >"$tmp/feat/more.txt"
printf 'AUTOCOMMIT_WIP=0\n' >"$tmp/feat/.cursor/harness.env"
before=$(commits "$tmp/feat")
runpc "$tmp/feat" >/dev/null
check "precompact: AUTOCOMMIT_WIP=0 -> no commit" "$before" "$(commits "$tmp/feat")"
rm "$tmp/feat/.cursor/harness.env"

mkdir "$tmp/plain" && git init -q -b "cursor/x" "$tmp/plain"
git -C "$tmp/plain" config user.email "$owner_email"
git -C "$tmp/plain" config user.name Owner
git -C "$tmp/plain" commit -q --allow-empty -m init
echo x >"$tmp/plain/f.txt"
before=$(commits "$tmp/plain")
runpc "$tmp/plain" >/dev/null
check "precompact: no owner.env -> no commit" "$before" "$(commits "$tmp/plain")"

git -C "$tmp/feat" checkout -q --detach
before=$(commits "$tmp/feat")
runpc "$tmp/feat" >/dev/null
check "precompact: detached HEAD -> no commit" "$before" "$(commits "$tmp/feat")"
git -C "$tmp/feat" checkout -q cursor/topic
out=$(runpc "$tmp/nonexistent")
check "precompact: not a repo -> {}" "{}" "$(printf '%s' "$out" | jq -c .)"

# ---------- session-start ----------
ss="$hooks/session-start.sh"
runss() { (cd "$tmp/elsewhere" && printf '{"session_id":"s1"}' | CURSOR_PROJECT_DIR="$1" "$ss" | jq -r '.additional_context // "none"'); }
check "session: shows branch" yes "$(runss "$tmp/feat" | grep -q "branch 'cursor/topic'" && echo yes || echo no)"
check "session: no warning on a clean branch" no "$(runss "$tmp/feat" | grep -q WARNING && echo yes || echo no)"
check "session: main branch warning" yes "$(runss "$tmp/main" | grep -q 'main branch' && echo yes || echo no)"
check "session: wrong identity warning" yes "$(runss "$tmp/badid" | grep -q 'WARNING' && echo yes || echo no)"
echo "state" >"$tmp/feat/.cursor/handoff.local.md"
check "session: handoff file noted" yes "$(runss "$tmp/feat" | grep -q 'handoff.local.md' && echo yes || echo no)"
check "session: not a repo -> {}" "{}" "$(cd "$tmp/elsewhere" && printf '{}' | CURSOR_PROJECT_DIR="$tmp/elsewhere" "$ss" | jq -c .)"
check "session: output is valid JSON" 0 "$(runss "$tmp/feat" >/dev/null; echo $?)"

# ---------- _lib: env_get never runs code ----------
# shellcheck disable=SC2016
printf 'A=1\nB="two words"\nC=$(touch %s/pwned)\n' "$tmp" >"$tmp/test.env"
# shellcheck source=../global/hooks/_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$hooks/_lib.sh"
check "env_get: plain value" 1 "$(env_get "$tmp/test.env" A x)"
check "env_get: quoted value" "two words" "$(env_get "$tmp/test.env" B x)"
check "env_get: missing key -> default" dflt "$(env_get "$tmp/test.env" Z dflt)"
env_get "$tmp/test.env" C x >/dev/null
check "env_get: does not run code" no "$([ -e "$tmp/pwned" ] && echo yes || echo no)"
check "env_get: missing file -> default" dflt "$(env_get "$tmp/none.env" A dflt)"

finish
