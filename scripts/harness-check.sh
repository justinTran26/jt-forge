#!/usr/bin/env bash
# Report whether a repo has the jt-forge files, and whether managed files are up to date.
#
# Usage: scripts/harness-check.sh [--strict] <repo-path>
#   Exit 1 when a file is MISSING or OUTDATED. With --strict, also when there is a WARN.
set -u

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
strict=0
target=""
for a in "$@"; do
  case "$a" in
    --strict) strict=1 ;;
    -h | --help)
      sed -n '2,6p' "$0"
      exit 0
      ;;
    *) target="$a" ;;
  esac
done
[ -n "$target" ] && [ -d "$target" ] || { echo "Usage: harness-check.sh [--strict] <repo-path>" >&2; exit 2; }
target=$(cd "$target" && pwd)

bad=0
warns=0
ok() { echo "OK        $1"; }
missing() { echo "MISSING   $1"; bad=$((bad + 1)); }
outdated() { echo "OUTDATED  $1 ($2)"; bad=$((bad + 1)); }
warn() { echo "WARN      $1"; warns=$((warns + 1)); }

# Files that must match the harness copy exactly.
managed() { # managed <repo-rel> <harness-file>
  if [ ! -f "$target/$1" ]; then missing "$1"; return; fi
  if cmp -s "$target/$1" "$2"; then ok "$1"; else outdated "$1" "differs from the harness copy"; fi
}
# Files the repo owns. They must exist.
present() {
  if [ -e "$target/$1" ]; then ok "$1"; else missing "$1"; fi
}

managed .cursor/hooks.json "$root/template/.cursor/hooks.json"
managed .cursor/hooks/guard-shell.sh "$root/global/hooks/guard-shell.sh"
for h in stop-verify guard-read pre-compact-wip session-start tdd-guard quality-on-edit remember-detect _lib; do
  managed ".cursor/hooks/$h.sh" "$root/global/hooks/$h.sh"
done
managed scripts/trash "$root/global/bin/trash"
managed scripts/file-length.sh "$root/template/scripts/file-length.sh"
managed .cursor/agents/plan-reviewer.md "$root/global/agents/plan-reviewer.md"
managed .cursor/agents/diff-reviewer.md "$root/global/agents/diff-reviewer.md"
managed .cursor/rules/10-coding-principles.mdc "$root/template/.cursor/rules/10-coding-principles.mdc"
managed scripts/check-author.sh "$root/template/scripts/check-author.sh"
managed scripts/verify "$root/template/scripts/verify"
managed .cursor/rules/00-core.mdc "$root/template/.cursor/rules/00-core.mdc"
managed .cursor/rules/security.mdc "$root/template/.cursor/rules/security.mdc"

for f in AGENTS.md .cursorignore .gitleaks.toml .pre-commit-config.yaml commitlint.config.mjs SECURITY.md \
  .cursor/harness.env .cursor/permissions.json .cursor/sandbox.json .cursor/environment.json .cursor/owner.env \
  .github/workflows/ci.yml .github/dependabot.yml .github/CODEOWNERS .github/pull_request_template.md; do
  present "$f"
done

if compgen -G "$target/scripts/verify.d/*.sh" >/dev/null; then ok "scripts/verify.d/*.sh"; else missing "scripts/verify.d/*.sh (no checks)"; fi

# Version.
if [ -f "$target/.cursor/.harness-version" ]; then
  have=$(tr -d '[:space:]' <"$target/.cursor/.harness-version")
  want=$(tr -d '[:space:]' <"$root/VERSION")
  if [ "$have" = "$want" ]; then ok "harness version $have"; else outdated ".cursor/.harness-version" "repo has $have, latest is $want"; fi
else
  missing ".cursor/.harness-version"
fi

# Content checks.
if [ -f "$target/AGENTS.md" ]; then
  grep -qE 'Never commit (or push )?to main' "$target/AGENTS.md" || warn "AGENTS.md has no 'Never commit to main' rule"
  ! grep -q '<one line' "$target/AGENTS.md" || warn "AGENTS.md still has template placeholders"
fi
if [ -f "$target/.github/CODEOWNERS" ] && grep -q '@OWNER_GITHUB' "$target/.github/CODEOWNERS"; then
  warn "CODEOWNERS still has the @OWNER_GITHUB placeholder"
fi
for f in .cursor/hooks/guard-shell.sh .cursor/hooks/guard-read.sh .cursor/hooks/stop-verify.sh .cursor/hooks/pre-compact-wip.sh .cursor/hooks/session-start.sh .cursor/hooks/tdd-guard.sh .cursor/hooks/quality-on-edit.sh .cursor/hooks/remember-detect.sh scripts/verify scripts/check-author.sh scripts/trash; do
  [ ! -f "$target/$f" ] || [ -x "$target/$f" ] || warn "$f is not executable"
done
if [ -f "$target/.cursor/owner.env" ]; then
  OWNER_EMAIL=$(sed -n 's/^OWNER_EMAIL="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$target/.cursor/owner.env" | head -n 1)
  cfg=$(git -C "$target" config user.email 2>/dev/null || true)
  [ -n "$OWNER_EMAIL" ] || warn "OWNER_EMAIL is empty in .cursor/owner.env"
  [ -z "$OWNER_EMAIL" ] || [ "$cfg" = "$OWNER_EMAIL" ] || warn "git user.email ('$cfg') is not the repo owner ('$OWNER_EMAIL')"
fi

# Rule size budget (scripts/rule-budget.sh). Long rule files cost context.
while IFS= read -r line; do
  case "$line" in "WARN rule-budget: "*) warn "${line#WARN rule-budget: }" ;; esac
done < <("$root/scripts/rule-budget.sh" "$target" 2>/dev/null || true)

echo ""
echo "harness-check: $bad problem(s), $warns warning(s)"
[ "$bad" -eq 0 ] || exit 1
[ "$strict" -eq 0 ] || [ "$warns" -eq 0 ] || exit 1
exit 0
