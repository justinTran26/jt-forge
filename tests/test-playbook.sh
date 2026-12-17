#!/usr/bin/env bash
# Tests for the playbook parts: topic module skills, the lean AGENTS.md template, the PR contract,
# the fresh-context review gate, the pruning skill, and Conventional Commits (commitlint).
# The real commitlint runs only when COMMITLINT_TOOLS points to a folder with
# node_modules/.bin/commitlint and @commitlint/config-conventional. Else that part prints SKIP.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
yn() { if "$@"; then echo yes; else echo no; fi; }
fm() { sed -n '2,/^---$/p' "$1" | sed -n "s/^$2: *//p" | head -n 1; } # frontmatter value

# ---------- topic modules (skills) ----------
for m in performance architecture typing readability ui git-review; do
  f="$root/global/skills/module-$m/SKILL.md"
  check "module-$m: exists" yes "$(yn [ -f "$f" ])"
  [ -f "$f" ] || continue
  check "module-$m: name matches folder" "module-$m" "$(fm "$f" name)"
  check "module-$m: description says when to use it" yes "$(yn grep -q '^description: Use when' "$f")"
  check "module-$m: has a Load when line" yes "$(yn grep -q '^Load when: ' "$f")"
  check "module-$m: each rule is tagged" 0 "$(grep -E '^[0-9]+\. ' "$f" | grep -cvE '\[(SENSOR|GUIDE)' || true)"
  check "module-$m: has sources" yes "$(yn grep -q '^Sources: .*https://' "$f")"
  check "module-$m: in the skill budget (60 lines)" yes "$(yn [ "$(wc -l <"$f" | tr -d ' ')" -le 60 ])"
  check "module-$m: listed in template AGENTS.md" yes "$(yn grep -q "module-$m" "$root/template/AGENTS.md")"
done
# Each script that a [SENSOR] tag names is a real file.
while IFS= read -r n; do
  check "sensor file exists: $n" yes "$(yn test -n "$(find "$root/global" "$root/template" "$root/stacks" -name "$n" -print -quit)")"
done < <(grep -ho 'SENSOR[^]]*' "$root"/global/skills/module-*/SKILL.md | grep -oE '[a-z0-9-]+\.sh' | sort -u)
for r in no-await-in-loop max-depth no-empty no-explicit-any max-lines-per-function; do
  check "sensor is wired: eslint $r" yes "$(yn grep -q "$r" "$root/stacks/expo-rn/verify.d/12-expo-size.sh")"
done
for r in ANN401 PGH003 E722 S110 PLR0915 C901; do
  check "sensor is wired: ruff $r" yes "$(yn grep -q "$r" "$root/stacks/fastapi/verify.d/22-fastapi-size.sh")"
done

# ---------- lean AGENTS.md template ----------
a="$root/template/AGENTS.md"
for s in 'Fast check' 'Targeted test' 'Full gate' '## Core protocol' '## Hard invariants' '## Topic modules' 'One in, one out' 'same mistake happens twice'; do
  check "AGENTS.md template: has '$s'" yes "$(yn grep -qF "$s" "$a")"
done
check "AGENTS.md template: under 60 lines" yes "$(yn [ "$(wc -l <"$a" | tr -d ' ')" -le 60 ])"

# ---------- PR contract ----------
for t in template/.github/pull_request_template.md .github/pull_request_template.md scripts/rule-pr-template.md; do
  for s in '## Why' '## What changed' '## Verification proof' '## Risk and rollback'; do
    check "PR contract: $t has '$s'" yes "$(yn grep -qx "$s" "$root/$t")"
  done
done

# ---------- review gate and pruning ----------
d="$root/global/agents/diff-reviewer.md"
check "diff-reviewer: read-only" true "$(fm "$d" readonly)"
check "diff-reviewer: name" diff-reviewer "$(fm "$d" name)"
check "diff-reviewer: has CRITICAL severity" yes "$(yn grep -q CRITICAL "$d")"
p="$root/global/skills/pr-ready/SKILL.md"
check "pr-ready: runs diff-reviewer" yes "$(yn grep -q diff-reviewer "$p")"
check "pr-ready: CRITICAL stops the PR" yes "$(yn grep -q 'CRITICAL finding stops the PR' "$p")"
check "pr-ready: review comes before the push" yes "$(yn [ "$(grep -n diff-reviewer "$p" | head -n 1 | cut -d: -f1)" -lt "$(grep -n 'before you push' "$p" | cut -d: -f1)" ])"
pr="$root/global/skills/prune-rules/SKILL.md"
check "prune-rules: manual only" true "$(fm "$pr" disable-model-invocation)"
for s in 'Model patch' 'Environment fact' 'House decision'; do
  check "prune-rules: has bucket '$s'" yes "$(yn grep -q "$s" "$pr")"
done
check "prune-rules: references rule-pr-template.md" yes "$(yn grep -q 'rule-pr-template.md' "$pr")"
check "prune-rules: passes --body-file" yes "$(yn grep -q -- '--body-file' "$pr")"
check "compound: ratchet (twice)" yes "$(yn grep -q 'happened twice' "$root/global/skills/compound/SKILL.md")"
check "compound: one in, one out" yes "$(yn grep -q 'One in, one out' "$root/global/skills/compound/SKILL.md")"
check "remember: one in, one out" yes "$(yn grep -q 'One in, one out' "$root/global/skills/remember/SKILL.md")"
check "rule-budget: hint names one in, one out" yes "$(yn grep -q 'one in, one out' "$root/scripts/rule-budget.sh")"

# ---------- Conventional Commits ----------
check "commitlint: template and root config are the same" yes "$(yn cmp -s "$root/template/commitlint.config.mjs" "$root/commitlint.config.mjs")"
check "commitlint: extends config-conventional" yes "$(yn grep -q '@commitlint/config-conventional' "$root/template/commitlint.config.mjs")"
for c in template/.pre-commit-config.yaml .pre-commit-config.yaml; do
  check "pre-commit ($c): commitlint hook" yes "$(yn grep -q 'id: commitlint$' "$root/$c")"
  check "pre-commit ($c): commit-msg stage" yes "$(yn grep -q 'stages: \[commit-msg\]' "$root/$c")"
  check "pre-commit ($c): installs commit-msg hooks" yes "$(yn grep -q '^default_install_hook_types: \[pre-commit, commit-msg\]' "$root/$c")"
  check "pre-commit ($c): other hooks stay on pre-commit" yes "$(yn grep -q '^default_stages: \[pre-commit\]' "$root/$c")"
done
for w in template/.github/workflows/ci.yml .github/workflows/ci.yml; do
  check "CI ($w): commitlint job" yes "$(yn grep -q 'commitlint --from' "$root/$w")"
done
v=$(sed -n 's/.*@commitlint\/config-conventional@\([0-9.]*\).*/\1/p' "$root/template/.pre-commit-config.yaml")
check "commitlint: pre-commit and CI pin the same config version" yes "$(yn grep -q "config-conventional@$v" "$root/template/.github/workflows/ci.yml")"

ct="${COMMITLINT_TOOLS:-}"
if [ -n "$ct" ] && [ -x "$ct/node_modules/.bin/commitlint" ]; then
  cp "$root/template/commitlint.config.mjs" "$tmp/"
  ln -s "$ct/node_modules" "$tmp/node_modules"
  cl() { (cd "$tmp" && printf '%s\n' "$1" | node_modules/.bin/commitlint >/dev/null 2>&1; echo $?); }
  check "commitlint real: feat(api): add users route -> ok" 0 "$(cl 'feat(api): add users route')"
  check "commitlint real: propose-rule title -> ok" 0 "$(cl 'docs(rules): use named exports, not default exports')"
  check "commitlint real: 'Added stuff' -> fails" 1 "$(cl 'Added stuff')"
  check "commitlint real: 'Rule: x' -> fails" 1 "$(cl 'Rule: use named exports')"
else
  echo "SKIP  real commitlint tests (set COMMITLINT_TOOLS)"
fi

finish
