#!/usr/bin/env bash
# Tests for Phase 3: tdd-guard, quality-on-edit, the compound nudge, file-length, and the stack checks.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
# The agent that runs these tests can export its own variables. Each case sets what it needs.
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME
hooks="$root/core/hooks"
run="$hooks/run"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
owner_email="owner@example.com"
mkrepo() { # mkrepo <dir>
  git init -q -b cursor/topic "$1"
  git -C "$1" config user.name Owner
  git -C "$1" config user.email "$owner_email"
  mkdir -p "$1/.harness" "$1/src" "$1/tests"
  printf 'OWNER_NAME="Owner"\nOWNER_EMAIL="%s"\n' "$owner_email" >"$1/.harness/owner.env"
  echo 'export const a = 1;' >"$1/src/a.ts"
  git -C "$1" add -A
  git -C "$1" commit -q -m init
}
yes_no() { if "$@"; then echo yes; else echo no; fi; }
events() { cat "$1/.git/jt-forge-events" 2>/dev/null; }

# ---------- tdd-guard ----------
r="$tmp/tdd"
mkrepo "$r"
tg() { # tg <file> [raw tool_input json]
  local ti="${2:-}"
  [ -n "$ti" ] || ti=$(jq -n --arg f "$1" '{file_path:$f}')
  jq -n --argjson ti "$ti" '{tool_name:"Write", tool_input:$ti}' | CURSOR_PROJECT_DIR="$r" "$run" grok tdd-guard | jq -r .permission
}
check "tdd: off by default -> allow" allow "$(tg "$r/src/a.ts")"
printf 'TDD_GUARD=1\nTDD_GUARD_IGNORE=^src/generated/\n' >"$r/.harness/harness.env"
git -C "$r" add -A && git -C "$r" commit -q -m policy
check "tdd: source edit, no test change -> deny" deny "$(tg "$r/src/a.ts")"
check "tdd: deny is logged for compound" yes "$(yes_no grep -q 'tdd-guard: code change before a test | src/a.ts' "$r/.git/jt-forge-events")"
check "tdd: relative path -> deny" deny "$(tg src/a.ts)"
check "tdd: tool_input as JSON string -> deny" deny "$(tg x '"{\"file_path\":\"src/a.ts\"}"')"
check "tdd: python source -> deny" deny "$(tg "$r/app/service.py")"
check "tdd: test file -> allow" allow "$(tg "$r/src/a.test.ts")"
check "tdd: tests/ folder -> allow" allow "$(tg "$r/tests/test_service.py")"
check "tdd: README -> allow" allow "$(tg "$r/README.md")"
check "tdd: config file -> allow" allow "$(tg "$r/eslint.config.mjs")"
check "tdd: .d.ts -> allow" allow "$(tg "$r/src/types.d.ts")"
check "tdd: scripts/ -> allow" allow "$(tg "$r/scripts/build.js")"
for d in .cursor .claude .gemini .harness; do
  check "tdd: $d/ -> allow" allow "$(tg "$r/$d/tool.js")"
done
check "tdd: TDD_GUARD_IGNORE -> allow" allow "$(tg "$r/src/generated/api.ts")"
check "tdd: no file path -> allow" allow "$(tg x '{}')"
echo 'test("a", () => {});' >"$r/src/a.test.ts"
check "tdd: new test file in work tree -> source allowed" allow "$(tg "$r/src/a.ts")"
git -C "$r" add -A && git -C "$r" commit -q -m test
echo 'def test_x(): pass' >"$r/tests/test_x.py"
check "tdd: changed python test -> source allowed" allow "$(tg "$r/src/a.ts")"
check "tdd: not a repo -> allow" allow "$(printf '{"tool_input":{"file_path":"/x/a.ts"}}' | CURSOR_PROJECT_DIR="$tmp" "$run" grok tdd-guard | jq -r .permission)"

# ---------- quality-on-edit ----------
q="$tmp/q"
mkrepo "$q"
mkdir -p "$q/backend/.venv/bin" "$q/apps/mobile/node_modules/.bin" "$q/apps/mobile/src"
echo 'x = 1' >"$q/backend/app.py"
echo 'export const b = 2;' >"$q/apps/mobile/src/b.ts"
fake() { # fake <path> <exit code> <output> [sleep seconds]
  printf '#!/usr/bin/env bash\nsleep %s\necho "%s $*"\nexit %s\n' "${4:-0}" "$3" "$2" >"$1"
  chmod +x "$1"
}
qe() { jq -n --arg f "$1" '{tool_name:"Write", tool_input:{file_path:$f}}' | CURSOR_PROJECT_DIR="$q" "$run" grok quality-on-edit; }
ctx() { qe "$1" | jq -r '.additional_context // "none"'; }

check "quality: no tools -> {}" "{}" "$(qe "$q/backend/app.py" | jq -c .)"
fake "$q/backend/.venv/bin/ruff" 1 "F401 unused import"
out=$(ctx "$q/backend/app.py")
check "quality: ruff error -> context" yes "$(yes_no grep -q 'F401 unused import' <<<"$out")"
check "quality: names the file" yes "$(yes_no grep -q 'backend/app.py' <<<"$out")"
check "quality: failure is logged" yes "$(yes_no grep -q 'quality: checks failed | backend/app.py' "$q/.git/jt-forge-events")"
fake "$q/backend/.venv/bin/ruff" 0 ok
check "quality: ruff clean -> {}" "{}" "$(qe "$q/backend/app.py" | jq -c .)"
fake "$q/backend/.venv/bin/mypy" 1 "error: Incompatible types"
check "quality: mypy off by default" "{}" "$(qe "$q/backend/app.py" | jq -c .)"
printf 'QUALITY_TYPECHECK=1\n' >"$q/.harness/harness.env"
check "quality: QUALITY_TYPECHECK=1 runs mypy" yes "$(yes_no grep -q 'Incompatible types' <<<"$(ctx "$q/backend/app.py")")"
rm -f "$q/.git/jt-forge-events"
fake "$q/backend/.venv/bin/ruff" 0 ok 5
printf 'QUALITY_TIMEOUT=1\n' >"$q/.harness/harness.env"
start=$(date +%s)
out=$(ctx "$q/backend/app.py")
took=$(($(date +%s) - start))
check "quality: slow tool -> timed out note" yes "$(yes_no grep -q 'timed out after 1s' <<<"$out")"
check "quality: timeout is fast (< 5 s)" yes "$(yes_no [ "$took" -lt 5 ])"
check "quality: timeout alone is not logged" no "$(yes_no [ -s "$q/.git/jt-forge-events" ])"
rm -f "$q/.harness/harness.env"
fake "$q/apps/mobile/node_modules/.bin/eslint" 1 "no-unused-vars"
fake "$q/apps/mobile/node_modules/.bin/prettier" 0 ok
out=$(ctx "$q/apps/mobile/src/b.ts")
check "quality: eslint error -> context" yes "$(yes_no grep -q '\[eslint\] failed' <<<"$out")"
check "quality: prettier pass not reported" no "$(yes_no grep -q prettier <<<"$out")"
check "quality: eslint gets the file" yes "$(yes_no grep -q 'apps/mobile/src/b.ts' <<<"$out")"
check "quality: markdown -> {}" "{}" "$(echo x >"$q/README.md"; qe "$q/README.md" | jq -c .)"
check "quality: missing file -> {}" "{}" "$(qe "$q/nope.py" | jq -c .)"
check "quality: file outside project -> {}" "{}" "$(echo 'x=1' >"$tmp/out.py"; qe "$tmp/out.py" | jq -c .)"
printf 'QUALITY_ON_EDIT=0\n' >"$q/.harness/harness.env"
check "quality: QUALITY_ON_EDIT=0 -> {}" "{}" "$(qe "$q/apps/mobile/src/b.ts" | jq -c .)"
rm -f "$q/.harness/harness.env"
if command -v ruff >/dev/null 2>&1; then
  rm "$q/backend/.venv/bin/ruff" "$q/backend/.venv/bin/mypy"
  printf 'import os\n' >"$q/backend/real.py"
  check "quality: real ruff finds F401" yes "$(yes_no grep -q F401 <<<"$(ctx "$q/backend/real.py")")"
fi

# ---------- compound nudge (stop hook) ----------
c="$tmp/c"
mkrepo "$c"
stopc() { printf '{"status":"completed","loop_count":%s}' "$1" | CURSOR_PROJECT_DIR="$c" "$run" grok stop-verify | jq -r '.followup_message // "none"'; }
check "compound: no events -> none" none "$(stopc 0)"
jq -n --arg d "$c" '{command:"rm -rf src", cwd:$d}' | "$run" grok guard-shell >/dev/null
check "compound: guard deny is logged" yes "$(yes_no grep -q 'guard-shell: Blocked: recursive rm' "$c/.git/jt-forge-events")"
out=$(stopc 1)
check "compound: events -> asks for compound skill" yes "$(yes_no grep -q 'compound skill' <<<"$out")"
check "compound: lists the event" yes "$(yes_no grep -q 'recursive rm' <<<"$out")"
check "compound: first event is not a repeat" no "$(yes_no grep -q '(repeat:' <<<"$out")"
check "compound: nudge states the ratchet" yes "$(yes_no grep -q 'Ratchet' <<<"$out")"
check "compound: says do not edit rules" yes "$(yes_no grep -q 'Do not edit any rule' <<<"$out")"
check "compound: events cleared after nudge" no "$(yes_no [ -e "$c/.git/jt-forge-events" ])"
check "compound: second stop -> none" none "$(stopc 2)"
jq -n --arg d "$c" '{command:"rm -rf src", cwd:$d}' | "$run" grok guard-shell >/dev/null
check "ratchet: history kept after the nudge" yes "$(yes_no [ -s "$c/.git/jt-forge-history" ])"
check "ratchet: same problem in a later session -> repeat" yes "$(yes_no grep -q 'recursive rm.*(repeat: seen 1 time' "$c/.git/jt-forge-events")"
check "ratchet: event keeps the detail" yes "$(yes_no grep -q '| Command: rm -rf src' "$c/.git/jt-forge-events")"
printf 'COMPOUND_NUDGE=0\n' >"$c/.harness/harness.env"
check "compound: COMPOUND_NUDGE=0 -> none" none "$(stopc 0 | grep -v 'uncommitted' || echo none)"
check "compound: events kept when off" yes "$(yes_no [ -s "$c/.git/jt-forge-events" ])"
for _ in $(seq 1 30); do jq -n --arg d "$c" '{command:"rm -rf src", cwd:$d}' | "$run" grok guard-shell >/dev/null; done
check "compound: event file is capped at 20 lines" 20 "$(wc -l <"$c/.git/jt-forge-events" | tr -d ' ')"
lev() { (
  # shellcheck source=/dev/null
  . "$hooks/lib/common.sh"
  log_event "$c" "$@"
); }
lev demo "a new kind of problem" "some detail"
check "ratchet: a new problem is not a repeat" "demo: a new kind of problem | some detail" "$(tail -n 1 "$c/.git/jt-forge-events" | cut -d' ' -f2-)"
check "ratchet: history keeps the key, not the detail" "demo: a new kind of problem" "$(tail -n 1 "$c/.git/jt-forge-history")"
for i in $(seq 1 205); do lev demo "problem $i"; done
check "ratchet: history is capped at 200 lines" 200 "$(wc -l <"$c/.git/jt-forge-history" | tr -d ' ')"

# ---------- file-length ----------
fl="$root/template/scripts/file-length.sh"
mkdir -p "$tmp/fl"
seq 1 450 >"$tmp/fl/long.py"
seq 1 10 >"$tmp/fl/short.py"
seq 1 450 >"$tmp/fl/long.txt"
out=$("$fl" --max 400 "$tmp/fl" py)
check "file-length: warns on long file" yes "$(yes_no grep -q 'long.py has 450 lines' <<<"$out")"
check "file-length: ignores other extensions" no "$(yes_no grep -q 'long.txt' <<<"$out")"
check "file-length: warn only -> exit 0" 0 "$("$fl" --max 400 "$tmp/fl" py >/dev/null; echo $?)"
check "file-length: --strict -> exit 1" 1 "$("$fl" --strict --max 400 "$tmp/fl" py >/dev/null; echo $?)"
check "file-length: under limit -> 0 files" yes "$(yes_no grep -q '0 file(s)' <<<"$("$fl" --max 500 "$tmp/fl" py)")"
check "file-length: bad usage -> exit 2" 2 "$("$fl" >/dev/null 2>&1; echo $?)"

# ---------- stack checks skip when tools are missing ----------
s="$tmp/s"
mkdir -p "$s/apps/mobile/app" "$s/backend/app" "$s/.cursor" "$s/scripts"
cp "$fl" "$s/scripts/"
cp "$root/stacks/expo-rn/files/apps/mobile/.dependency-cruiser.cjs" "$s/apps/mobile/"
cp "$root/stacks/fastapi/files/backend/.importlinter" "$s/backend/"
sk() { (cd "$s" && PATH=/usr/bin:/bin bash "$root/stacks/$1" 2>&1); }
check "expo layers: no depcruise -> SKIPPED" yes "$(yes_no grep -q SKIPPED <<<"$(sk expo-rn/verify.d/11-expo-layers.sh)")"
check "expo size: no eslint -> SKIPPED" yes "$(yes_no grep -q SKIPPED <<<"$(sk expo-rn/verify.d/12-expo-size.sh)")"
check "fastapi layers: no import-linter -> SKIPPED" yes "$(yes_no grep -q SKIPPED <<<"$(sk fastapi/verify.d/21-fastapi-layers.sh)")"
check "fastapi size: no ruff -> exit 0" 0 "$(sk fastapi/verify.d/22-fastapi-size.sh >/dev/null; echo $?)"

# ---------- config files are valid ----------
if command -v node >/dev/null 2>&1; then
  n=$(cd "$s/apps/mobile" && node -e 'const c=require("./.dependency-cruiser.cjs"); console.log(c.forbidden.filter(r=>r.severity==="error").length)')
  check "depcruise config loads, 5 error rules" 5 "$n"
fi
n=$(python3 - "$s/backend/.importlinter" <<'PY'
import configparser, sys
c = configparser.ConfigParser()
c.read(sys.argv[1])
print(c["importlinter"]["root_package"], c["importlinter:contract:layers"]["type"])
PY
)
check "import-linter config parses" "app layers" "$n"

finish
