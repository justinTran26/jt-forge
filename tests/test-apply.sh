#!/usr/bin/env bash
# Run apply.sh on a scratch repo, then harness-check.sh and check-author.sh.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
repo="$tmp/scratch"
owner="123+scratchowner@users.noreply.github.com"
git init -q -b main "$repo"
git -C "$repo" config user.name "scratchowner"
git -C "$repo" config user.email "$owner"
git -C "$repo" commit -q --allow-empty -m init

# dry-run adds nothing
"$root/scripts/apply.sh" --dry-run --stack expo-rn "$repo" >"$tmp/dry.log" 2>&1
check "dry-run exit 0" "0" "$?"
check "dry-run adds no files" "0" "$(find "$repo" -type f -not -path '*/.git/*' | wc -l | tr -d ' ')"

# apply
"$root/scripts/apply.sh" --stack expo-rn --stack fastapi "$repo" >"$tmp/apply.log" 2>&1
check "apply exit 0" "0" "$?"
for f in AGENTS.md .cursorignore .cursor/hooks.json .cursor/hooks/guard-shell.sh .cursor/owner.env \
  .cursor/rules/mobile.mdc .cursor/rules/backend.mdc scripts/verify scripts/verify.d/10-expo-rn.sh \
  scripts/verify.d/20-fastapi.sh scripts/check-author.sh .github/workflows/ci.yml .github/CODEOWNERS; do
  check "has $f" "yes" "$([ -f "$repo/$f" ] && echo yes || echo no)"
done
check "CODEOWNERS uses owner" "1" "$(grep -c '^\*  *@scratchowner' "$repo/.github/CODEOWNERS")"
check "dependabot has npm + pip + actions" "3" "$(grep -c 'package-ecosystem' "$repo/.github/dependabot.yml")"
check "owner.env email" "1" "$(grep -c "OWNER_EMAIL=\"$owner\"" "$repo/.cursor/owner.env")"
check "scripts are executable" "yes" "$([ -x "$repo/scripts/verify" ] && [ -x "$repo/.cursor/hooks/guard-shell.sh" ] && echo yes || echo no)"
for f in .cursor/harness.env .cursor/hooks/_lib.sh .cursor/hooks/guard-read.sh .cursor/hooks/pre-compact-wip.sh \
  .cursor/hooks/session-start.sh .cursor/hooks/stop-verify.sh scripts/trash .cursor/rules/10-coding-principles.mdc \
  .cursor/hooks/tdd-guard.sh .cursor/hooks/quality-on-edit.sh .cursor/agents/plan-reviewer.md .cursor/agents/diff-reviewer.md commitlint.config.mjs scripts/file-length.sh \
  apps/mobile/.dependency-cruiser.cjs backend/.importlinter scripts/verify.d/11-expo-layers.sh scripts/verify.d/12-expo-size.sh \
  scripts/verify.d/21-fastapi-layers.sh scripts/verify.d/22-fastapi-size.sh scripts/ci-setup.d/10-expo-rn.sh scripts/ci-setup.d/20-fastapi.sh; do
  check "has $f" "yes" "$([ -f "$repo/$f" ] && echo yes || echo no)"
done
check "harness.env: TDD guard off by default" "1" "$(grep -c '^TDD_GUARD=0$' "$repo/.cursor/harness.env")"
check "CI runs ci-setup.d before verify" "1" "$(grep -c 'for f in scripts/ci-setup.d' "$repo/.github/workflows/ci.yml")"
check "trash script is executable" "yes" "$([ -x "$repo/scripts/trash" ] && echo yes || echo no)"
check "harness.env: JS package manager set by expo-rn stack" "1" "$(grep -c '^PACKAGE_MANAGER_JS=npm$' "$repo/.cursor/harness.env")"
check "harness.env: Python package manager set by fastapi stack" "1" "$(grep -c '^PACKAGE_MANAGER_PY=uv$' "$repo/.cursor/harness.env")"
check "harness.env: other keys kept" "1" "$(grep -c '^AUTOCOMMIT_WIP=1$' "$repo/.cursor/harness.env")"
check "hooks.json lists all 8 hook events" "8" "$(jq '.hooks | length' "$repo/.cursor/hooks.json")"
check "every hooks.json command exists" "0" "$(jq -r '.hooks[][].command' "$repo/.cursor/hooks.json" | while read -r c; do [ -x "$repo/$c" ] || echo miss; done | wc -l | tr -d ' ')"
check "nothing committed by apply" "1" "$(git -C "$repo" rev-list --count HEAD)"

# harness-check: AGENTS.md placeholders give a WARN, exit 0
"$root/scripts/harness-check.sh" "$repo" >"$tmp/check1.log" 2>&1
check "harness-check exit 0 after apply" "0" "$?"
check "harness-check warns about placeholders" "yes" "$(grep -q '^WARN .*placeholders' "$tmp/check1.log" && echo yes || echo no)"
"$root/scripts/harness-check.sh" --strict "$repo" >/dev/null 2>&1
check "harness-check --strict exit 1 (warnings)" "1" "$?"

# re-apply is a no-op
"$root/scripts/apply.sh" --stack expo-rn --stack fastapi "$repo" >"$tmp/apply2.log" 2>&1
check "re-apply adds nothing" "1" "$(grep -c '^Done: 0 added, 0 overwritten' "$tmp/apply2.log")"

# customised AGENTS.md is skipped, not overwritten
echo "my own agents file" >"$repo/AGENTS.md"
"$root/scripts/apply.sh" --stack expo-rn --stack fastapi "$repo" >"$tmp/apply3.log" 2>&1
check "customised AGENTS.md reported as SKIP" "1" "$(grep -c '^SKIP .*AGENTS.md' "$tmp/apply3.log")"
check "customised AGENTS.md kept" "my own agents file" "$(cat "$repo/AGENTS.md")"

# outdated managed file is reported
echo "# tampered" >>"$repo/.cursor/hooks/guard-shell.sh"
"$root/scripts/harness-check.sh" "$repo" >"$tmp/check2.log" 2>&1
check "harness-check exit 1 for outdated hook" "1" "$?"
check "harness-check reports OUTDATED" "yes" "$(grep -q '^OUTDATED .*guard-shell.sh' "$tmp/check2.log" && echo yes || echo no)"
# missing file is reported
rm "$repo/SECURITY.md"
"$root/scripts/harness-check.sh" "$repo" >"$tmp/check3.log" 2>&1
check "harness-check reports MISSING" "yes" "$(grep -q '^MISSING .*SECURITY.md' "$tmp/check3.log" && echo yes || echo no)"
# --force restores
"$root/scripts/apply.sh" --force --stack expo-rn --stack fastapi "$repo" >/dev/null 2>&1
"$root/scripts/harness-check.sh" "$repo" >/dev/null 2>&1
check "after --force, harness-check exit 0" "0" "$?"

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
git switch -q -c cursor/test
git config user.email "$owner"
echo a >a.txt && git add a.txt && git commit -q -m "by owner"
out=$(./scripts/check-author.sh "HEAD~1..HEAD" 2>&1)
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

finish
