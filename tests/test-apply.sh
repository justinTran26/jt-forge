#!/usr/bin/env bash
# Run apply.sh on scratch repos: each agent, updates, merges, and a 0.5 repo.
# Then harness-check.sh, scripts/verify, and check-author.sh.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gitconfig"
: >"$GIT_CONFIG_GLOBAL"
owner="123+scratchowner@users.noreply.github.com"
yes_no() { if "$@"; then echo yes; else echo no; fi; }
new_repo() {
  git init -q -b main "$1"
  git -C "$1" config user.name "scratchowner"
  git -C "$1" config user.email "$owner"
  git -C "$1" commit -q --allow-empty -m init
}
apply() { "$root/scripts/apply.sh" "$@" 2>&1; }
hcheck() { "$root/scripts/harness-check.sh" "$@" 2>&1; }
rc() { "$@" >/dev/null 2>&1; echo $?; }
files() { find "$1" \( -type f -o -type l \) -not -path '*/.git/*' | LC_ALL=C sort; }
snap() { files "$1" | while IFS= read -r f; do printf '%s %s\n' "$(cksum <"$f")" "$f"; done | cksum; }
lock_val() { sed -n "s/^$2=//p" "$1/.harness/lock"; }
# decision <agent> <repo>: send a force push to the installed guard. Print the decision.
decision() {
  local c="git push --force"
  case "$1" in
    claude) jq -n --arg c "$c" --arg d "$2" '{hook_event_name:"PreToolUse",tool_input:{command:$c},cwd:$d}' ;;
    gemini) jq -n --arg c "$c" --arg d "$2" '{hook_event_name:"BeforeTool",tool_input:{command:$c},cwd:$d}' ;;
    antigravity) jq -n --arg c "$c" --arg d "$2" '{hookEventName:"PreToolUse",toolCall:{name:"run_command",args:{CommandLine:$c}},workspacePaths:[$d],cwd:$d}' ;;
    grok) jq -n --arg c "$c" --arg d "$2" '{hook_event_name:"beforeShellExecution",command:$c,cwd:$d}' ;;
  esac | (cd "$2" && .harness/hooks/run "$1" guard-shell) | jq -r '.hookSpecificOutput.permissionDecision // .decision // .permission'
}

# ---------- arguments ----------
repo="$tmp/scratch repo" # a path with a space
new_repo "$repo"
check "no path -> exit 2" 2 "$(rc apply)"
check "unknown option -> exit 2" 2 "$(rc apply --nope "$repo")"
check "unknown agent -> exit 2" 2 "$(rc apply --agent codex "$repo")"
check "unknown stack -> exit 2" 2 "$(rc apply --stack rails "$repo")"
check "--stack without a value -> exit 2" 2 "$(rc apply --stack)"
check "not a repo -> exit 1" 1 "$(rc apply "$tmp")"
check "bad GitHub name -> exit 1" 1 "$(rc apply --owner-github 'a|b&c' "$repo")"
check "--help -> exit 0" 0 "$(rc apply --help)"

# ---------- dry run ----------
apply --dry-run --agent all --stack expo-rn "$repo" >"$tmp/dry.log"
check "dry-run exit 0" 0 "$?"
check "dry-run adds no files" "" "$(files "$repo")"
check "dry-run lists the files" yes "$(yes_no grep -q '^add  *AGENTS.md' "$tmp/dry.log")"

# ---------- all agents, two stacks ----------
apply --agent all --stack expo-rn --stack fastapi "$repo" >"$tmp/apply.log"
check "apply exit 0" 0 "$?"
for f in .agents/hooks.json .agents/rules/mobile.md .agents/rules/00-core.md .agents/agents/diff-reviewer.md \
  .harness/hooks/lib/agent-antigravity.sh AGENTS.md CLAUDE.md GEMINI.md .cursorignore .geminiignore .claude/settings.json .gemini/settings.json \
  .cursor/hooks.json .cursor/permissions.json .cursor/sandbox.json .cursor/environment.json \
  .harness/hooks/run .harness/hooks/guard-shell.sh .harness/hooks/guard-read.sh .harness/hooks/tdd-guard.sh \
  .harness/hooks/quality-on-edit.sh .harness/hooks/remember-detect.sh .harness/hooks/stop-verify.sh \
  .harness/hooks/pre-compact-wip.sh .harness/hooks/session-start.sh .harness/hooks/lib/common.sh \
  .harness/hooks/lib/agent-claude.sh .harness/harness.env .harness/owner.env .harness/lock \
  .claude/rules/mobile.md .gemini/rules/mobile.md .cursor/rules/mobile.mdc .cursor/rules/backend.mdc \
  .claude/rules/10-coding-principles.md .cursor/rules/10-coding-principles.mdc \
  .claude/agents/plan-reviewer.md .gemini/agents/diff-reviewer.md .cursor/agents/diff-reviewer.md \
  scripts/verify scripts/check-author.sh scripts/file-length.sh scripts/trash scripts/usage-report \
  scripts/verify.d/10-expo-rn.sh scripts/verify.d/11-expo-layers.sh scripts/verify.d/12-expo-size.sh \
  scripts/verify.d/20-fastapi.sh scripts/verify.d/21-fastapi-layers.sh scripts/verify.d/22-fastapi-size.sh \
  scripts/ci-setup.d/10-expo-rn.sh scripts/ci-setup.d/20-fastapi.sh commitlint.config.mjs SECURITY.md \
  apps/mobile/.dependency-cruiser.cjs backend/.importlinter .github/workflows/ci.yml .github/CODEOWNERS; do
  check "has $f" yes "$(yes_no test -f "$repo/$f")"
done
for f in scripts/verify scripts/trash scripts/usage-report scripts/check-author.sh .harness/hooks/run .harness/hooks/guard-shell.sh; do
  check "executable: $f" yes "$(yes_no test -x "$repo/$f")"
done
check "no skills without --with-skills" no "$(yes_no test -e "$repo/.claude/skills")"
check "no 0.5 files" no "$(yes_no test -e "$repo/.cursor/hooks")"
check "CODEOWNERS uses owner" 1 "$(grep -c '^\*  *@scratchowner' "$repo/.github/CODEOWNERS")"
check "dependabot has npm + pip + actions" 3 "$(grep -c 'package-ecosystem' "$repo/.github/dependabot.yml")"
check "owner.env email" 1 "$(grep -c "OWNER_EMAIL=\"$owner\"" "$repo/.harness/owner.env")"
check "CI runs ci-setup.d before verify" 1 "$(grep -c 'for f in scripts/ci-setup.d' "$repo/.github/workflows/ci.yml")"
for kv in TDD_GUARD=0 PACKAGE_MANAGER_JS=npm PACKAGE_MANAGER_PY=uv AUTOCOMMIT_WIP=1 USAGE_LOG=1 ASK_FALLBACK=deny; do
  check "harness.env: $kv" 1 "$(grep -cx "$kv" "$repo/.harness/harness.env")"
done
check "lock: VERSION" "$(cat "$root/VERSION")" "$(lock_val "$repo" VERSION)"
check "lock: AGENTS" "claude antigravity gemini grok" "$(lock_val "$repo" AGENTS)"
check "lock: STACKS" "expo-rn fastapi" "$(lock_val "$repo" STACKS)"
check "lock: SKILLS" 0 "$(lock_val "$repo" SKILLS)"
check "nothing committed by apply" 1 "$(git -C "$repo" rev-list --count HEAD)"
check "note about the main branch" yes "$(yes_no grep -q "the repo is on 'main'" "$tmp/apply.log")"
for a in claude antigravity gemini grok; do
  check "$a: installed guard denies a force push" deny "$(decision "$a" "$repo")"
done

# ---------- harness-check ----------
out=$(hcheck "$repo")
check "harness-check exit 0 after apply" 0 "$(rc hcheck "$repo")"
check "harness-check prints OK lines" yes "$(yes_no grep -qx 'OK        .claude/settings.json' <<<"$out")"
check "harness-check warns about placeholders" yes "$(yes_no grep -q '^WARN .*placeholders' <<<"$out")"
check "harness-check --strict exit 1 (warnings)" 1 "$(rc hcheck --strict "$repo")"
check "harness-check without a path -> exit 2" 2 "$(rc hcheck)"

# ---------- second run: no change. The lock gives the defaults. ----------
before=$(snap "$repo")
out=$(apply "$repo")
check "second run changes nothing" "$before" "$(snap "$repo")"
check "second run says so" yes "$(yes_no grep -q '^Done: 0 added, 0 updated, 0 merged, .* 0 skipped, 0 problem' <<<"$out")"

# ---------- edits: owned files stay, managed files need --update ----------
echo "my own agents file" >"$repo/AGENTS.md"
echo "# tampered" >>"$repo/.harness/hooks/guard-shell.sh"
echo "SIZE_STRICT=1" >>"$repo/.harness/harness.env"
for f in .claude/settings.json .gemini/settings.json; do
  jq '.model = "mine" | .hooks.Stop = ((.hooks.Stop // []) + [{hooks:[{type:"command",command:"echo mine"}]}])' "$repo/$f" >"$tmp/j"
  cat "$tmp/j" >"$repo/$f"
done
out=$(apply "$repo")
check "edited AGENTS.md is a SKIP" 1 "$(grep -c '^SKIP .*AGENTS.md' <<<"$out")"
check "edited hook is a SKIP without --update" yes "$(yes_no grep -q '^SKIP .*guard-shell.sh .*--update' <<<"$out")"
check "SKIP shows the diff" yes "$(yes_no grep -q -- '-# tampered' <<<"$out")"
check "edited hook kept without --update" 1 "$(grep -c '^# tampered' "$repo/.harness/hooks/guard-shell.sh")"
out=$(hcheck "$repo")
check "harness-check exit 1 for an old hook" 1 "$(rc hcheck "$repo")"
check "harness-check reports OUTDATED" yes "$(yes_no grep -q '^OUTDATED .*guard-shell.sh' <<<"$out")"
check "harness-check: user keys are not OUTDATED" no "$(yes_no grep -q '^OUTDATED .*settings.json' <<<"$out")"
before=$(snap "$repo")
apply --update --dry-run "$repo" >/dev/null
check "--update --dry-run changes nothing" "$before" "$(snap "$repo")"
apply --update "$repo" >"$tmp/up.log"
check "--update exit 0" 0 "$?"
check "--update replaces the hook" yes "$(yes_no cmp -s "$root/core/hooks/guard-shell.sh" "$repo/.harness/hooks/guard-shell.sh")"
check "--update updates only the hook" 1 "$(grep -c '^update ' "$tmp/up.log")"
check "--update keeps AGENTS.md" "my own agents file" "$(cat "$repo/AGENTS.md")"
check "--update keeps the policy" 1 "$(grep -c '^SIZE_STRICT=1' "$repo/.harness/harness.env")"
for f in .claude/settings.json .gemini/settings.json; do
  check "--update keeps user keys in $f" "mine 1" "$(jq -r '"\(.model) \([.hooks.Stop[].hooks[] | select(.command == "echo mine")] | length)"' "$repo/$f")"
done
apply --force "$repo" >/dev/null
check "--force (0.5) keeps AGENTS.md" "my own agents file" "$(cat "$repo/AGENTS.md")"

# old wiring in a settings file is OUTDATED, and a plain run merges it
jq 'del(.hooks.PreToolUse)' "$repo/.claude/settings.json" >"$tmp/j" && cat "$tmp/j" >"$repo/.claude/settings.json"
check "harness-check: missing wiring is OUTDATED" yes "$(yes_no grep -q '^OUTDATED .*\.claude/settings.json' <<<"$(hcheck "$repo")")"
apply "$repo" >/dev/null
check "a plain run repairs the wiring" 0 "$(rc hcheck "$repo")"

# missing file, wrong mode, old version
rm "$repo/SECURITY.md"
check "harness-check reports MISSING" yes "$(yes_no grep -q '^MISSING .*SECURITY.md' <<<"$(hcheck "$repo")")"
apply "$repo" >/dev/null
chmod -x "$repo/.harness/hooks/run"
check "harness-check: hook not executable" yes "$(yes_no grep -q '^WARN .*hooks/run is not executable' <<<"$(hcheck "$repo")")"
apply --update "$repo" >/dev/null
check "--update repairs the mode" yes "$(yes_no test -x "$repo/.harness/hooks/run")"
sed 's/^VERSION=.*/VERSION=0.9.0/' "$repo/.harness/lock" >"$tmp/lock" && cat "$tmp/lock" >"$repo/.harness/lock"
check "harness-check: old lock version" yes "$(yes_no grep -q '^OUTDATED  .harness/lock (repo has 0.9.0' <<<"$(hcheck "$repo")")"
echo 'AGENTS=../x' >"$repo/.harness/lock"
check "harness-check: damaged lock -> exit 1" 1 "$(rc hcheck "$repo")"
check "apply: damaged lock -> exit 1" 1 "$(rc apply "$repo")"

# ---------- one agent at a time ----------
for a in claude antigravity gemini grok; do
  r="$tmp/one-$a"
  new_repo "$r"
  apply --agent "$a" --stack fastapi "$r" >/dev/null
  check "only $a: exit 0" 0 "$?"
  check "only $a: harness-check" 0 "$(rc hcheck "$r")"
  check "only $a: lock" "$a" "$(lock_val "$r" AGENTS)"
  check "only $a: guard denies" deny "$(decision "$a" "$r")"
  want="" have=""
  case "$a" in claude) want=.claude ;; antigravity) want=.agents ;; gemini) want=.gemini ;; grok) want=.cursor ;; esac
  for d in .claude .agents .gemini .cursor; do [ ! -d "$r/$d" ] || have="$have$d"; done
  check "only $a: no other agent folder" "$want" "$have"
done
r="$tmp/one-claude"
out=$(apply --agent gemini --with-skills "$r")
check "other agent: note that claude left the lock" yes "$(yes_no grep -q 'NOTE: claude is no longer' <<<"$out")"
check "other agent: claude files stay" yes "$(yes_no test -f "$r/.claude/settings.json")"
check "other agent: stack comes from the lock" fastapi "$(lock_val "$r" STACKS)"
check "--with-skills copies skills" yes "$(yes_no test -f "$r/.gemini/skills/verify/SKILL.md")"
check "--with-skills is in the lock" 1 "$(lock_val "$r" SKILLS)"
rm "$r/.gemini/skills/verify/SKILL.md"
check "harness-check knows the skills" yes "$(yes_no grep -q '^MISSING .*skills/verify' <<<"$(hcheck "$r")")"
mkdir -p "$r/sub"
check "a subfolder is not a target" 1 "$(rc apply "$r/sub")"

# ---------- the default agents: not gemini (legacy), unless it is named or in the lock ----------
r="$tmp/default"
new_repo "$r"
apply "$r" >/dev/null
check "default agents" "claude antigravity grok" "$(lock_val "$r" AGENTS)"
check "default agents: no Gemini CLI files" "no no" "$(yes_no test -e "$r/.gemini") $(yes_no test -e "$r/GEMINI.md")"
r="$tmp/one-gemini"
apply "$r" >/dev/null
check "gemini in the lock stays" gemini "$(lock_val "$r" AGENTS)"

# ---------- antigravity: merge, second run, update, checks ----------
r="$tmp/ag"
new_repo "$r"
mkdir -p "$r/.agents"
echo '{"mine":{"Stop":[{"command":"beep"}]}}' >"$r/.agents/hooks.json"
out=$(apply --agent antigravity --stack expo-rn --with-skills "$r")
check "antigravity: hooks.json is merged" yes "$(yes_no grep -q '^merge .*\.agents/hooks.json' <<<"$out")"
check "antigravity: the other group survives" "beep mine jt-forge" "$(jq -r '"\(.mine.Stop[0].command) \(keys_unsorted | join(" "))"' "$r/.agents/hooks.json")"
check "antigravity: note about trust" yes "$(yes_no grep -q '^NOTE: Antigravity .*trust' <<<"$out")"
check "antigravity: skills" yes "$(yes_no test -f "$r/.agents/skills/verify/SKILL.md")"
check "antigravity: each rule has a valid trigger" "0 4" \
  "$(for f in "$r"/.agents/rules/*.md; do sed -n 2p "$f"; done | grep -cvxE 'trigger: (always_on|glob|model_decision)') $(find "$r/.agents/rules" -type f | wc -l | tr -d ' ')"
check "antigravity: harness-check OK" "0 yes" "$(rc hcheck "$r") $(yes_no grep -qx 'OK        .agents/hooks.json' <<<"$(hcheck "$r")")"
before=$(snap "$r")
apply "$r" >/dev/null
check "antigravity: second run changes nothing" "$before" "$(snap "$r")"
jq '.["jt-forge"].enabled = false' "$r/.agents/hooks.json" >"$tmp/j" && cat "$tmp/j" >"$r/.agents/hooks.json"
echo "# tampered" >>"$r/.agents/rules/00-core.md"
rm "$r/.agents/agents/diff-reviewer.md"
out=$(hcheck "$r")
check "antigravity: harness-check OUTDATED twice, MISSING once" "2 1" "$(grep -cE '^OUTDATED  \.agents/(hooks.json|rules/00-core.md)' <<<"$out") $(grep -c '^MISSING   .agents/agents/diff-reviewer.md' <<<"$out")"
apply --update "$r" >/dev/null
check "antigravity: --update repairs all" "$before" "$(snap "$r")"
echo "no frontmatter" >"$r/.agents/rules/mine.md"
awk 'BEGIN { print "---\ntrigger: manual\n---"; for (i = 0; i < 2500; i++) printf "0123456789" }' >"$r/.agents/rules/long.md"
out=$(hcheck "$r")
check "antigravity: a rule without a trigger is a WARN" 1 "$(grep -c '^WARN .*mine.md has no valid trigger' <<<"$out")"
check "antigravity: a rule over 24000 bytes is a WARN" 1 "$(grep -c '^WARN .*long.md has 250.. bytes' <<<"$out")"

# ---------- a repo with its own files ----------
r="$tmp/own"
new_repo "$r"
mkdir -p "$r/.claude" "$r/.gemini"
echo '{"permissions":{"allow":["Bash(make *)"]},"attribution":{"commit":"mine"}}' >"$r/.claude/settings.json"
printf '// my note\n{"theme":"x"}\n' >"$r/.gemini/settings.json"
cp "$r/.gemini/settings.json" "$tmp/gemini.orig"
echo "my gemini notes" >"$r/GEMINI.md"
echo "my claude notes" >"$r/CLAUDE.md"
out=$(apply --agent all --update "$r")
check "JSON with comments -> exit 1" 1 "$(rc apply "$r")"
check "JSON with comments: file unchanged" yes "$(yes_no cmp -s "$tmp/gemini.orig" "$r/.gemini/settings.json")"
check "JSON with comments: PROBLEM line" yes "$(yes_no grep -q '^PROBLEM .*\.gemini/settings.json' <<<"$out")"
check "JSON with comments: prints what to add" yes "$(yes_no grep -q 'hooks/run gemini guard-shell' <<<"$out")"
check "JSON with comments: other files are done" yes "$(yes_no test -f "$r/.harness/lock")"
check "user value wins" mine "$(jq -r .attribution.commit "$r/.claude/settings.json")"
check "user permission stays, ours is added" "true true" "$(jq -r '.permissions.allow | "\(index("Bash(make *)") != null) \(index("Bash(git status *)") != null)"' "$r/.claude/settings.json")"
check "own GEMINI.md is not replaced" "my gemini notes" "$(cat "$r/GEMINI.md")"
check "own CLAUDE.md is not replaced" "my claude notes" "$(cat "$r/CLAUDE.md")"
out=$(hcheck "$r")
check "harness-check: CLAUDE.md has no import" yes "$(yes_no grep -q '^WARN .*CLAUDE.md does not import' <<<"$out")"
check "harness-check: Gemini settings OUTDATED" yes "$(yes_no grep -q '^OUTDATED .*\.gemini/settings.json' <<<"$out")"

# ---------- a 0.5 repo ----------
r="$tmp/old"
new_repo "$r"
mkdir -p "$r/.cursor/hooks" "$r/.cursor/rules"
echo 0.5.0 >"$r/.cursor/.harness-version"
echo '#!/bin/sh' >"$r/.cursor/hooks/guard-shell.sh"
echo '{"version":1,"hooks":{"stop":[{"command":".cursor/hooks/stop-verify.sh"}]}}' >"$r/.cursor/hooks.json"
printf '# my policy\nAUTOCOMMIT_WIP=0\nTDD_GUARD=1\nTDD_GUARD_IGNORE=^a=b/\nSIZE_STRICT=1\nMY_KEY=kept' >"$r/.cursor/harness.env"
printf 'OWNER_NAME="Old Owner"\nOWNER_EMAIL="old@example.com"\nOWNER_GITHUB="oldowner"\n' >"$r/.cursor/owner.env"
echo "old agents text" >"$r/AGENTS.md"
old_files=$(files "$r")
out=$(hcheck "$r")
check "0.5 repo: harness-check exit 1" 1 "$(rc hcheck "$r")"
check "0.5 repo: harness-check names the fix" yes "$(yes_no grep -q '^OUTDATED  0.5 layout .*apply.sh --update' <<<"$out")"
before=$(snap "$r")
apply --update --dry-run "$r" >/dev/null
check "0.5 repo: dry-run changes nothing" "$before" "$(snap "$r")"
out=$(apply "$r")
check "0.5 repo without --update: keep the old hooks" yes "$(yes_no grep -q 'Keep .cursor/hooks/ for now' <<<"$out")"
out=$(apply --update "$r")
check "0.5 repo: lists the old files" 4 "$(grep -cE '^  \.cursor/(hooks/|harness.env|owner.env|.harness-version)$' <<<"$out")"
check "0.5 repo: hooks.json is replaced" yes "$(yes_no grep -q 'hooks/run grok' "$r/.cursor/hooks.json")"
for kv in AUTOCOMMIT_WIP=0 TDD_GUARD=1 "TDD_GUARD_IGNORE=^a=b/" SIZE_STRICT=1 MY_KEY=kept ASK_FALLBACK=deny BRANCH_PREFIX= COMMIT_NUDGE=1; do
  check "0.5 repo: policy $kv" 1 "$(grep -cxF -- "$kv" "$r/.harness/harness.env")"
done
check "0.5 repo: policy comment kept" 1 "$(grep -cxF '# my policy' "$r/.harness/harness.env")"
check "0.5 repo: no key twice" "" "$(sed -n 's/^\([A-Z_]*\)=.*/\1/p' "$r/.harness/harness.env" | sort | uniq -d)"
check "0.5 repo: owner carried over" 1 "$(grep -cxF 'OWNER_EMAIL="old@example.com"' "$r/.harness/owner.env")"
check "0.5 repo: CODEOWNERS uses the old owner" yes "$(yes_no grep -q '@oldowner' "$r/.github/CODEOWNERS")"
check "0.5 repo: old files stay" "" "$(while IFS= read -r f; do [ -f "$f" ] || echo "$f"; done <<<"$old_files")"
check "0.5 repo: AGENTS.md stays" "old agents text" "$(cat "$r/AGENTS.md")"
check "0.5 repo: guard denies" deny "$(decision grok "$r")"

# scripts/verify: no checks -> exit 1. With a check -> exit 0.
vrepo="$tmp/vrepo"
git init -q -b main "$vrepo"
mkdir -p "$vrepo/scripts"
cp "$root/template/scripts/verify" "$vrepo/scripts/verify"
(cd "$vrepo" && ./scripts/verify >/dev/null 2>&1)
check "verify with no checks fails" "1" "$?"
mkdir -p "$vrepo/scripts/verify.d"
printf '#!/usr/bin/env bash\necho check ran\n' >"$vrepo/scripts/verify.d/10-x.sh"
(cd "$vrepo" && ./scripts/verify >/dev/null 2>&1)
check "verify with a passing check passes" "0" "$?"

# check-author
cd "$repo" || exit 1
git switch -q -c feat/test
git config user.email "$owner"
echo a >a.txt && git add a.txt && git commit -q -m "by owner"
out=$(env -u GITHUB_ACTIONS ./scripts/check-author.sh "HEAD~1..HEAD" 2>&1)
check "check-author OK for owner commit" "check-author: OK" "$out"
GIT_AUTHOR_NAME="Cursor Agent" GIT_AUTHOR_EMAIL="cursoragent@cursor.com" GIT_COMMITTER_NAME="Cursor Agent" GIT_COMMITTER_EMAIL="cursoragent@cursor.com" git commit -q --allow-empty -m "by tool"
env -u GITHUB_ACTIONS ./scripts/check-author.sh "HEAD~1..HEAD" >"$tmp/ca.log" 2>&1
check "check-author warn exits 0 by default" "0" "$?"
check "check-author warns for tool commit" "yes" "$(grep -q 'WARNING: commit .*author is' "$tmp/ca.log" && echo yes || echo no)"
./scripts/check-author.sh --strict "HEAD~1..HEAD" >/dev/null 2>&1
check "check-author --strict exits 1" "1" "$?"
git config user.email "wrong@example.com"
env -u GITHUB_ACTIONS ./scripts/check-author.sh --config-only >"$tmp/ca2.log" 2>&1
check "check-author --config-only warns on wrong config" "yes" "$(grep -q 'WARNING: git user.email' "$tmp/ca2.log" && echo yes || echo no)"
GITHUB_ACTIONS=true ./scripts/check-author.sh "HEAD~1..HEAD" >"$tmp/ca3.log" 2>&1
check "check-author uses ::warning:: in CI" "yes" "$(grep -q '^::warning::' "$tmp/ca3.log" && echo yes || echo no)"

# check-author: tool names of all four agents, in names, Co-authored-by lines, and bylines
git config user.email "$owner"
author_log() { env -u GITHUB_ACTIONS ./scripts/check-author.sh "HEAD~1..HEAD" 2>&1; }
while IFS='|' read -r n e; do
  GIT_AUTHOR_NAME="$n" GIT_AUTHOR_EMAIL="$e" git commit -q --allow-empty -m "by a tool"
  check "check-author: tool author ($n)" yes "$(yes_no grep -q 'looks like a tool' <<<"$(author_log)")"
  git commit -q --allow-empty -m "work" -m "Co-authored-by: $n <$e>"
  check "check-author: Co-authored-by ($n)" yes "$(yes_no grep -q 'tool Co-authored-by' <<<"$(author_log)")"
  git commit -q --allow-empty -m "work" -m "Generated with [$n](https://example.com)"
  check "check-author: byline ($n)" yes "$(yes_no grep -q 'tool byline' <<<"$(author_log)")"
done <<'EOF'
Claude|noreply@anthropic.example.com
Antigravity|antigravity@example.com
Gemini CLI|gemini@example.com
Grok|grok@example.com
Cursor Agent|cursoragent@example.com
EOF
git commit -q --allow-empty -m "docs: made by hand" -m "Co-authored-by: A Person <person@example.com>"
check "check-author: a person is fine" "check-author: OK" "$(author_log)"

# check-author reads owner.env as data
evil="$tmp/evil"
new_repo "$evil"
mkdir -p "$evil/.harness" "$evil/.cursor"
{
  echo "touch $tmp/ran1"
  echo "OWNER_NAME=\"\$(touch $tmp/ran2)\""
  echo "OWNER_EMAIL=\"\`touch $tmp/ran3\`$owner\""
} >"$evil/.harness/owner.env"
(cd "$evil" && "$root/template/scripts/check-author.sh" --config-only >/dev/null 2>&1)
check "check-author: owner.env is not executed" "" "$(find "$tmp" -name 'ran[123]')"
echo "OWNER_EMAIL=old@example.com" >"$evil/.cursor/owner.env"
echo "OWNER_EMAIL='$owner'" >"$evil/.harness/owner.env"
out=$(cd "$evil" && "$root/template/scripts/check-author.sh" --config-only 2>&1)
check "check-author: .harness/owner.env wins" "check-author: OK" "$out"
rm "$evil/.harness/owner.env"
out=$(cd "$evil" && env -u GITHUB_ACTIONS "$root/template/scripts/check-author.sh" --config-only 2>&1)
check "check-author: 0.5 owner.env is the fallback" yes "$(yes_no grep -q 'old@example.com' <<<"$out")"

finish
