#!/usr/bin/env bash
# Tests for Phase 4: remember-detect, the remember stop nudge, the guard for propose-rule.sh,
# propose-rule.sh, sync-global.sh, and rule-budget.sh.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
# The agent that runs these tests can export its own variables. Each case sets what it needs.
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME
run="$root/core/hooks/run"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
yes_no() { if "$@"; then echo yes; else echo no; fi; }
export GIT_CONFIG_GLOBAL="$tmp/gitconfig"
git config --global user.name "Tester"
git config --global user.email "tester@example.com"
git config --global init.defaultBranch main

# ---------- remember-detect: matcher ----------
r="$tmp/repo"
git init -q -b cursor/topic "$r"
git -C "$r" commit -q --allow-empty -m init
mkdir -p "$r/.harness"
pend="$r/.git/jt-forge-remember"
det() { jq -n --arg p "$1" '{prompt:$p}' | CURSOR_PROJECT_DIR="$r" "$run" grok remember-detect; }
while IFS= read -r p; do
  rm -f "$pend"
  out=$(det "$p")
  check "detect yes: $p" yes "$(yes_no [ -s "$pend" ])"
  check "continue true: $p" '{"continue":true}' "$(printf '%s' "$out" | jq -c .)"
done <<'EOF'
From now on, use pnpm.
always use named exports
Never commit to main without a PR.
Please remember to run tests first.
Stop using any in TypeScript.
You should always add types.
going forward write tests in vitest
New rule: no default exports.
I want you to never use var.
ok so always use tabs
Don't ever use force push.
Fix the login bug. From now on, add a test first.
EOF
while IFS= read -r p; do
  rm -f "$pend"
  out=$(det "$p")
  check "detect no: $p" no "$(yes_no [ -s "$pend" ])"
  check "continue true: $p" '{"continue":true}' "$(printf '%s' "$out" | jq -c .)"
done <<'EOF'
why does this always fail?
I never got the email.
never mind, it works
Is it always faster?
Remember when we fixed this?
Stop the server.
The function should always return a value.
We always deploy on Fridays.
Use the `always` keyword in the docs.
Always the same error here.
can you fix the login page
Can you always use pnpm from now on?
EOF
rm -f "$pend"
# shellcheck disable=SC2016 # literal backticks
det "$(printf 'Fix this:\n```\n// always use x\n```\n')" >/dev/null
check "detect no: rule text only inside a code block" no "$(yes_no [ -s "$pend" ])"
det "Please fix it. From now on, use pnpm. Thanks." >/dev/null
check "detect: saves only the rule sentence" "From now on, use pnpm." "$(cat "$pend")"
rm -f "$pend"
det "always $(printf 'x%.0s' $(seq 1 400))" >/dev/null
check "detect: saved text is capped at 300 characters" yes "$(yes_no [ "$(wc -c <"$pend" | tr -d ' ')" -le 301 ])"
rm -f "$pend"
check "detect: malformed input -> continue true" '{"continue":true}' "$(printf 'nope' | CURSOR_PROJECT_DIR="$r" "$run" grok remember-detect | jq -c .)"
printf 'REMEMBER_DETECT=0\n' >"$r/.harness/harness.env"
det "From now on, use pnpm." >/dev/null
check "detect: REMEMBER_DETECT=0 -> nothing saved" no "$(yes_no [ -e "$pend" ])"
rm -f "$r/.harness/harness.env"
mkdir -p "$tmp/home" "$tmp/plain"
jq -n '{prompt:"From now on, use pnpm."}' | HOME="$tmp/home" CURSOR_PROJECT_DIR="$tmp/plain" "$run" grok remember-detect >/dev/null
check "detect: not a repo -> saved in ~/.harness/state" yes "$(yes_no [ -s "$tmp/home/.harness/state/remember-pending" ])"

# ---------- stop hook: remember nudge ----------
stopr() { printf '{"status":"completed","loop_count":%s}' "$1" | CURSOR_PROJECT_DIR="$r" "$run" grok stop-verify | jq -r '.followup_message // "none"'; }
det "From now on, use pnpm." >/dev/null
out=$(stopr 0)
check "stop: asks for the remember skill" yes "$(yes_no grep -q 'remember skill' <<<"$out")"
check "stop: quotes the rule" yes "$(yes_no grep -q 'From now on, use pnpm.' <<<"$out")"
check "stop: asks to show the PR text first" yes "$(yes_no grep -q 'PR text before' <<<"$out")"
check "stop: pending file cleared" no "$(yes_no [ -e "$pend" ])"
check "stop: second stop -> none" none "$(stopr 1)"
printf 'Rule 1.\nRule 2.\nRule 3.\nRule 4.\n' >"$pend"
out=$(stopr 0)
check "stop: quotes first 3 pending rules" yes "$(yes_no grep -q 'Rule 3.' <<<"$out")"
check "stop: keeps 4th pending rule" yes "$(yes_no [ -s "$pend" ])"
out=$(stopr 1)
check "stop: next stop quotes 4th rule" yes "$(yes_no grep -q 'Rule 4.' <<<"$out")"
check "stop: pending file cleared after 4th" no "$(yes_no [ -e "$pend" ])"
out=$(printf '{"status":"completed","loop_count":0}' | HOME="$tmp/home" CURSOR_PROJECT_DIR="$tmp/plain" "$run" grok stop-verify | jq -r '.followup_message // "none"')
check "stop: non-repo pending rule handled" yes "$(yes_no grep -q 'From now on, use pnpm.' <<<"$out")"
check "stop: non-repo pending file cleared" no "$(yes_no [ -e "$tmp/home/.harness/state/remember-pending" ])"
mkdir -p "$r/.harness"
printf 'OWNER_NAME="Tester"\nOWNER_EMAIL="tester@example.com"\n' >"$r/.harness/owner.env"
echo "uncommitted" >"$r/work.txt"
det "From now on, use strict mode." >/dev/null
out=$(stopr 0)
check "stop: dirty repo + pending rule -> commit nudge first" yes "$(yes_no grep -q 'Commit them now' <<<"$out")"
git -C "$r" add -A && git -C "$r" commit -q -m "work"
out=$(stopr 1)
check "stop: after commit -> remember nudge still runs" yes "$(yes_no grep -q 'use strict mode' <<<"$out")"
rm -f "$r/.harness/owner.env" "$pend"

# ---------- guard: propose-rule.sh asks first ----------
gd() { jq -n --arg c "$1" --arg d "$r" '{command:$c, cwd:$d}' | "$run" grok guard-shell | jq -r .permission; }
check "guard: propose-rule.sh -> ask" ask "$(gd 'jt-forge/scripts/propose-rule.sh --scope global --rule "Use pnpm." --body-file /tmp/b.md')"
check "guard: bash propose-rule.sh -> ask" ask "$(gd 'bash scripts/propose-rule.sh --scope global')"
check "guard: propose-rule.sh --dry-run -> allow" allow "$(gd 'scripts/propose-rule.sh --dry-run --scope global --rule x --body-file b.md')"
check "guard: propose-rule.sh --dry-run with && inside quotes -> allow" allow "$(gd 'scripts/propose-rule.sh --dry-run --scope global --rule "use && and --help" --body-file b.md')"
check "guard: propose-rule.sh --help -> allow" allow "$(gd 'scripts/propose-rule.sh --help')"
check "guard: --dry-run inside --rule -> ask" ask "$(gd 'scripts/propose-rule.sh --scope global --rule "Pass --dry-run first" --body-file b.md')"
check "guard: --help inside --body-file -> ask" ask "$(gd 'scripts/propose-rule.sh --scope global --rule x --body-file --help')"
check "guard: --dry-run in comment -> ask" ask "$(gd 'scripts/propose-rule.sh --scope global --rule x --body-file b.md # --dry-run')"
check "guard: --dry-run in chained cmd -> ask" ask "$(gd 'echo --dry-run && scripts/propose-rule.sh --scope global --rule x --body-file b.md')"

# ---------- propose-rule.sh ----------
seed="$tmp/seed"
mkdir -p "$seed"
(cd "$root" && git ls-files -co --exclude-standard -z | xargs -0 -I{} cp --parents {} "$seed/" 2>/dev/null) ||
  (cd "$root" && tar --exclude=.git -cf - . | tar -xf - -C "$seed")
git init -q -b main "$seed"
git -C "$seed" add -A
git -C "$seed" commit -q -m seed
git clone -q --bare "$seed" "$tmp/origin.git"
clone="$tmp/clone"
git clone -q "$tmp/origin.git" "$clone"
owner_email=$(sed -n 's/^OWNER_EMAIL="\(.*\)"$/\1/p' "$clone/.harness/owner.env")
mkdir -p "$tmp/bin"
cat >"$tmp/bin/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$tmp/gh.args"
while [ \$# -gt 0 ]; do [ "\$1" = "--body-file" ] && cp "\$2" "$tmp/gh.body"; shift; done
echo "https://github.com/example/jt-forge/pull/99"
EOF
chmod +x "$tmp/bin/gh"
body="$tmp/body.md"
cat >"$body" <<'EOF'
## Why
### Rule
Use named exports, not default exports.
### Scope
global. It applies to all TypeScript repos.
## What changed
- One rule line in the global user rules.
### Conflicts
- None.
## Verification proof
### Research
- TypeScript handbook on modules. https://www.typescriptlang.org/docs/handbook/modules/reference.html
### Criticism
- Some frameworks need default exports for route files.
## Risk and rollback
Recommendation: merge. Rollback: revert the PR.
EOF
pr() { PATH="$tmp/bin:$PATH" JT_FORGE_DIR="$clone" "$root/scripts/propose-rule.sh" "$@" 2>&1; }
prc() { PATH="$tmp/bin:$PATH" JT_FORGE_DIR="$clone" "$root/scripts/propose-rule.sh" "$@" >/dev/null 2>&1; echo $?; }
remote_has() { git --git-dir="$tmp/origin.git" show-ref --verify --quiet "refs/heads/$1"; }
main_before=$(git --git-dir="$tmp/origin.git" rev-parse main)

check "propose: --help -> exit 0" 0 "$(prc --help)"
check "propose: no clone -> exit 1" 1 "$(JT_FORGE_DIR="$tmp/none" HOME="$tmp/none" "$root/scripts/propose-rule.sh" --scope global --rule x --body-file "$body" >/dev/null 2>&1; echo $?)"
check "propose: no clone -> clear message" yes "$(yes_no grep -q 'no jt-forge clone found' <<<"$(JT_FORGE_DIR="$tmp/none" "$root/scripts/propose-rule.sh" --scope global --rule x --body-file "$body" 2>&1)")"
check "propose: bad scope -> exit 1" 1 "$(prc --scope everywhere --rule x --body-file "$body")"
grep -v '^### Criticism' "$body" >"$tmp/nocrit.md"
check "propose: missing section -> exit 1" 1 "$(prc --scope global --rule x --body-file "$tmp/nocrit.md")"
grep -v '^## Risk and rollback' "$body" >"$tmp/norisk.md"
check "propose: missing PR contract heading -> exit 1" 1 "$(prc --scope global --rule x --body-file "$tmp/norisk.md")"
check "propose: missing heading -> names it" yes "$(yes_no grep -q 'Risk and rollback' <<<"$(pr --scope global --rule x --body-file "$tmp/norisk.md")")"
check "propose: non-conventional --title -> exit 1" 1 "$(prc --dry-run --scope global --rule "Use named exports." --title "Rule: use named exports" --body-file "$body")"
check "propose: single-letter word lowercases subject" yes "$(yes_no grep -qF 'docs(rules): a short rule' <<<"$(pr --dry-run --scope global --rule "A short rule." --body-file "$body")")"
check "propose: explicit --slug keeps prefix before colon" yes "$(yes_no grep -q '^== Branch: rule/fix-custom-slug$' <<<"$(pr --dry-run --scope global --rule "Use named exports." --slug "fix:custom-slug" --body-file "$body")")"
# shellcheck disable=SC2088 # literal tilde path to verify privacy rejection
for bad in "/Users/someone/project" "/home/someone/x" "/workspace/thing" "~/secret-app/file.ts" "\$HOME/work/repo" "mail me: person@mail.test" "token ghp_abcdefghijklmnopqrstuvwxyz0123"; do
  { cat "$body"; echo "$bad"; } >"$tmp/bad.md"
  check "propose: private data stops it ($bad)" 1 "$(prc --scope global --rule "Use named exports." --body-file "$tmp/bad.md")"
done
{ cat "$body"; echo "Commits use $owner_email. Docs in ~/jt-forge, ~/.harness, ~/.claude, ~/.gemini, and ~/.cursor."; } >"$tmp/ok.md"
check "propose: no-reply email and jt-forge paths allowed (dry run)" 0 "$(prc --dry-run --scope global --rule "Use named exports." --body-file "$tmp/ok.md")"
mkdir -p "$tmp/fbhome/jt-forge" "$tmp/fbhome/code"
ln -s "$clone" "$tmp/fbhome/code/jt-forge"
check "propose: invalid ~/jt-forge falls back to ~/code/jt-forge" 0 "$(HOME="$tmp/fbhome" "$root/scripts/propose-rule.sh" --dry-run --scope global --rule "Use named exports." --body-file "$body" >/dev/null 2>&1; echo $?)"

out=$(pr --dry-run --scope global --rule "Use named exports, not default exports." --body-file "$body")
check "dry run: shows the added line" yes "$(yes_no grep -q '^+- Use named exports, not default exports.' <<<"$out")"
check "dry run: shows the PR text" yes "$(yes_no grep -q '### Criticism' <<<"$out")"
check "dry run: title is a Conventional Commit" yes "$(yes_no grep -qF 'docs(rules): use named exports, not default exports' <<<"$out")"
check "dry run: no local branch" no "$(yes_no git -C "$clone" show-ref --verify --quiet refs/heads/rule/use-named-exports-not-default-exports)"
check "dry run: clone is clean" "" "$(git -C "$clone" status --porcelain)"
check "dry run: no worktree left" 1 "$(git -C "$clone" worktree list | wc -l | tr -d ' ')"

git -C "$clone" config user.email "someone-else@example.com"
out=$(pr --scope global --rule "Use named exports, not default exports." --body-file "$body")
br="rule/use-named-exports-not-default-exports"
check "propose: prints the PR URL" yes "$(yes_no grep -q 'pull/99' <<<"$out")"
check "propose: branch pushed" yes "$(yes_no remote_has "$br")"
check "propose: remote main unchanged" "$main_before" "$(git --git-dir="$tmp/origin.git" rev-parse main)"
check "propose: commit author is the owner" "$owner_email" "$(git --git-dir="$tmp/origin.git" log -1 --format=%ae "$br")"
check "propose: committer is the owner" "$owner_email" "$(git --git-dir="$tmp/origin.git" log -1 --format=%ce "$br")"
check "propose: rule added to user-rules.md" yes "$(yes_no grep -qxF -- '- Use named exports, not default exports.' <<<"$(git --git-dir="$tmp/origin.git" show "$br:core/rules/user-rules.md")")"
check "propose: one commit on top of main" 1 "$(git --git-dir="$tmp/origin.git" rev-list --count "main..$br")"
check "propose: gh base main" yes "$(yes_no grep -q -- "--base main --head $br" "$tmp/gh.args")"
check "propose: PR body has the sections" yes "$(yes_no grep -q '## Risk and rollback' "$tmp/gh.body")"
check "propose: commit message is a Conventional Commit" "docs(rules): use named exports, not default exports" "$(git --git-dir="$tmp/origin.git" log -1 --format=%s "$br")"
check "propose: PR body names the branch" yes "$(yes_no grep -qF "$br" "$tmp/gh.body")"
check "propose: PR body has no local path" no "$(yes_no grep -qE "$tmp|/home/|/Users/" "$tmp/gh.body")"
check "propose: back on main after" main "$(git -C "$clone" rev-parse --abbrev-ref HEAD)"
check "propose: same branch again -> exit 1" 1 "$(prc --scope global --rule "Use named exports, not default exports." --body-file "$body")"

existing=$(grep -m1 '^- ' "$clone/core/rules/user-rules.md" | sed 's/^- //')
check "propose: duplicate rule -> exit 1" 1 "$(prc --scope global --rule "$existing" --body-file "$body" --slug dup)"
check "propose: failure leaves no branch" no "$(yes_no git -C "$clone" show-ref --verify --quiet refs/heads/rule/dup)"
check "propose: failure returns to main" main "$(git -C "$clone" rev-parse --abbrev-ref HEAD)"
check "propose: failed dry run leaves no worktree" 1 "$(prc --dry-run --scope global --rule "$existing" --body-file "$body" >/dev/null; git -C "$clone" worktree list | wc -l | tr -d ' ')"
cat >"$tmp/newfile.patch" <<'EOF'
diff --git a/untracked-test.md b/untracked-test.md
new file mode 100644
index 0000000..ce01362
--- /dev/null
+++ b/untracked-test.md
@@ -0,0 +1 @@
+hello
EOF
check "propose: failed patch+rule cleans untracked files" "" "$(prc --no-push --patch "$tmp/newfile.patch" --scope global --rule "$existing" --body-file "$body" --slug bad-new >/dev/null; git -C "$clone" status --porcelain)"
mkdir -p "$tmp/failbin"
printf '#!/usr/bin/env bash\nexit 1\n' >"$tmp/failbin/gh"
chmod +x "$tmp/failbin/gh"
check "propose: gh failure exits 1" 1 "$(PATH="$tmp/failbin:$PATH" JT_FORGE_DIR="$clone" "$root/scripts/propose-rule.sh" --scope global --rule "Handle failed gh." --body-file "$body" --slug gh-fail >/dev/null 2>&1; echo $?)"
check "propose: gh failure returns to main" main "$(git -C "$clone" rev-parse --abbrev-ref HEAD)"
check "propose: gh failure removes local branch" no "$(yes_no git -C "$clone" show-ref --verify --quiet refs/heads/rule/gh-fail)"
# shellcheck disable=SC2016 # literal backticks
(cd "$clone" && printf -- '- Check `a\\nb`.\n' >>core/rules/user-rules.md && git commit -q -am "add backslash rule" && git push -q origin main)
# shellcheck disable=SC2016 # literal backticks
check "propose: --remove backslash line -> exit 0" 0 "$(prc --no-push --scope global --rule "Rule after backslash." --remove '- Check `a\nb`.' --body-file "$body" --slug rm-bs)"
# shellcheck disable=SC2016 # literal backticks
check "propose: --remove drops backslash line" no "$(yes_no grep -qxF -- '- Check `a\nb`.' <<<"$(git -C "$clone" show rule/rm-bs:core/rules/user-rules.md)")"

old=$(grep -m1 '^- ' "$clone/core/rules/user-rules.md")
check "propose: --remove + --no-push -> exit 0" 0 "$(prc --no-push --scope global --rule "Ask before big decisions." --remove "$old" --body-file "$body" --slug merge-rule)"
check "propose: --remove drops the old line" no "$(yes_no grep -qxF -- "$old" <<<"$(git -C "$clone" show rule/merge-rule:core/rules/user-rules.md)")"
check "propose: --no-push does not push" no "$(yes_no remote_has rule/merge-rule)"
check "propose: --remove unknown line -> exit 1" 1 "$(prc --no-push --scope global --rule "Rule B." --remove "- not a real line" --body-file "$body" --slug bad-remove)"
check "propose: stack scope -> exit 0" 0 "$(prc --no-push --scope stack:expo-rn --rule "Use FlashList for long lists." --body-file "$body" --slug flashlist)"
check "propose: stack rule in mobile.md" yes "$(yes_no grep -q 'Use FlashList' <<<"$(git -C "$clone" show rule/flashlist:stacks/expo-rn/rules/mobile.md)")"
check "propose: unknown stack -> exit 1" 1 "$(prc --no-push --scope stack:rails --rule "x y" --body-file "$body")"
(cd "$clone" && printf '\nCheck the docs first.\n' >>skills/verify/SKILL.md && git diff >"$tmp/skill.patch" && git checkout -q -- .)
check "propose: --patch + --title -> exit 0" 0 "$(prc --no-push --patch "$tmp/skill.patch" --title "docs(skills): check the docs first" --body-file "$body")"
check "propose: patch applied on branch" yes "$(yes_no grep -q 'Check the docs first.' <<<"$(git -C "$clone" show rule/check-the-docs-first:skills/verify/SKILL.md)")"
(cd "$clone" && printf '\nLook twice.\n' >>core/agents/plan-reviewer.md && printf '#!/bin/sh\ntouch "%s/ran"\n' "$tmp" >scripts/build.sh && git diff >"$tmp/agent.patch" && git checkout -q -- .)
check "propose: patch on a subagent -> exit 0" 0 "$(prc --no-push --patch "$tmp/agent.patch" --title "docs(agents): look twice" --body-file "$body")"
check "propose: generated plugin files are updated" yes "$(yes_no grep -q 'Look twice.' <<<"$(git -C "$clone" show rule/look-twice:adapters/claude/plugin/agents/plan-reviewer.md)")"
check "propose: code in the patch is not run" no "$(yes_no [ -e "$tmp/ran" ])"
check "propose: template scope -> exit 0" 0 "$(prc --no-push --scope template --rule "Name things well." --body-file "$body" --slug names)"
check "propose: template rule in 00-core.md" yes "$(yes_no grep -q 'Name things well' <<<"$(git -C "$clone" show rule/names:template/rules/00-core.md)")"
check "propose: main has no new commit" 0 "$(git -C "$clone" rev-list --count origin/main..main)"
check "propose: --patch without --title -> exit 1" 1 "$(prc --no-push --patch "$tmp/skill.patch" --body-file "$body")"
echo dirty >>"$clone/README.md"
check "propose: dirty clone -> exit 1" 1 "$(prc --no-push --scope global --rule "Rule C." --body-file "$body")"
git -C "$clone" checkout -q -- README.md

# ---------- sync-global.sh ----------
other="$tmp/other"
git clone -q "$tmp/origin.git" "$other"
echo "- A merged rule." >>"$other/core/rules/user-rules.md"
git -C "$other" commit -q -am "Rule: a merged rule"
git -C "$other" push -q origin main
mkdir -p "$tmp/synchome/.claude" "$tmp/synchome/.cursor"
sync="$clone/scripts/sync-global.sh"
head_before=$(git -C "$clone" rev-parse HEAD)
out=$(HOME="$tmp/synchome" "$sync" --dry-run 2>&1)
check "sync dry run: lists the new commit" yes "$(yes_no grep -q 'Rule: a merged rule' <<<"$out")"
check "sync dry run: shows install plan" yes "$(yes_no grep -q 'dry-run' <<<"$out")"
check "sync dry run: clone unchanged" "$head_before" "$(git -C "$clone" rev-parse HEAD)"
check "sync dry run: nothing installed" no "$(yes_no [ -e "$tmp/synchome/.cursor/hooks.json" ])"
HOME="$tmp/synchome" "$sync" >/dev/null 2>&1
check "sync: clone at origin/main" "$(git --git-dir="$tmp/origin.git" rev-parse main)" "$(git -C "$clone" rev-parse HEAD)"
check "sync: global files installed" yes "$(yes_no [ -x "$tmp/synchome/.harness/hooks/remember-detect.sh" ])"
check "sync: both agents installed" "yes yes" "$(yes_no [ -f "$tmp/synchome/.claude/settings.json" ]) $(yes_no [ -f "$tmp/synchome/.cursor/hooks.json" ])"
HOME="$tmp/synchome" "$clone/scripts/install-global.sh" --agent grok --uninstall >/dev/null 2>&1
HOME="$tmp/synchome" "$sync" >/dev/null 2>&1
check "sync: installs only the agents in the manifest" "yes no" "$(yes_no [ -f "$tmp/synchome/.claude/settings.json" ]) $(yes_no [ -f "$tmp/synchome/.cursor/hooks.json" ])"
git -C "$clone" switch -q rule/flashlist
check "sync: not on main -> exit 1" 1 "$(HOME="$tmp/synchome" "$sync" >/dev/null 2>&1; echo $?)"
git -C "$clone" switch -q main
check "sync: --help -> exit 0" 0 "$("$sync" --help >/dev/null; echo $?)"

# ---------- rule-budget.sh and harness-check ----------
b="$tmp/budget"
mkdir -p "$b/.cursor/rules" "$b/.claude/rules" "$b/.gemini/rules"
seq 1 70 | sed 's/^/- rule /' >"$b/AGENTS.md"
seq 1 10 >"$b/.cursor/rules/ok.mdc"
out=$("$root/scripts/rule-budget.sh" "$b")
check "budget: long AGENTS.md warns" yes "$(yes_no grep -q 'AGENTS.md has 70 lines' <<<"$out")"
check "budget: short rule file is fine" no "$(yes_no grep -q 'ok.mdc' <<<"$out")"
for f in .claude/rules/long.md .gemini/rules/long.md .cursor/rules/long.mdc; do
  seq 1 50 >"$b/$f"
  check "budget: $f warns" yes "$(yes_no grep -qF "$f has 50 lines" <<<"$("$root/scripts/rule-budget.sh" "$b")")"
done
check "budget: warn only -> exit 0" 0 "$("$root/scripts/rule-budget.sh" "$b" >/dev/null; echo $?)"
check "budget: --strict -> exit 1" 1 "$("$root/scripts/rule-budget.sh" --strict "$b" >/dev/null; echo $?)"
check "budget: env override" yes "$(yes_no grep -q 'ok.mdc has 10 lines' <<<"$(RULE_BUDGET_MDC=5 "$root/scripts/rule-budget.sh" "$b")")"
check "budget: jt-forge itself is within budget" 0 "$("$root/scripts/rule-budget.sh" --strict "$root" >/dev/null; echo $?)"
check "harness-check: reports the budget warning" yes "$(yes_no grep -q '^WARN .*AGENTS.md has 70 lines' <<<"$("$root/scripts/harness-check.sh" "$b" 2>&1)")"

finish
