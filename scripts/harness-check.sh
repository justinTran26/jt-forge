#!/usr/bin/env bash
# Report whether a repo has the jt-forge files, and whether managed files are up to date. Changes nothing.
# The agents, stacks, and skills come from .harness/lock. The file list comes from scripts/lib/stage.sh.
#
# Usage: scripts/harness-check.sh [--strict] <repo-path>
#   Exit 1 when a file is MISSING or OUTDATED. With --strict, also when there is a WARN. Exit 2: wrong usage.
set -u

HARNESS_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
strict=0
target=""
for a in "$@"; do
  case "$a" in
    --strict) strict=1 ;;
    -h | --help)
      sed -n '2,6p' "$0"
      exit 0
      ;;
    -*)
      echo "Unknown option: $a" >&2
      exit 2
      ;;
    *) target="$a" ;;
  esac
done
[ -n "$target" ] && [ -d "$target" ] || { echo "Usage: harness-check.sh [--strict] <repo-path>" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq is not installed. Install it first." >&2; exit 1; }
target=$(cd "$target" && pwd)

# shellcheck source=lib/stage.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/stage.sh"
# shellcheck source=lib/merge.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/merge.sh"
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

bad=0
warns=0
ok() { echo "OK        $1"; }
missing() { echo "MISSING   $1"; bad=$((bad + 1)); }
outdated() { echo "OUTDATED  $1 ($2)"; bad=$((bad + 1)); }
warn() { echo "WARN      $1"; warns=$((warns + 1)); }

# env_val <file> <KEY>: read KEY=value as data. The file is never executed.
env_val() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" | tail -n 1 | sed -e "s/^[\"']//" -e "s/[\"']\$//"
}

check_file() { # check_file <class> <path> [<extra>]
  local src="$work/tree/$2" dst="$target/$2" have want
  if [ ! -f "$dst" ]; then missing "$2"; return; fi
  case "$1" in
    managed)
      if ! cmp -s "$src" "$dst"; then outdated "$2" "differs from the harness copy"; return; fi
      ;;
    json)
      if ! settings_current "$3" "$dst" "$src"; then outdated "$2" "the jt-forge hooks are not up to date"; return; fi
      ;;
    block)
      cat "$dst" >"$work/block"
      if ! block_set "$work/block" "$src" || ! cmp -s "$work/block" "$dst"; then
        outdated "$2" "the jt-forge block is not up to date"
        return
      fi
      ;;
    lock)
      have=$(env_val "$dst" VERSION)
      want=$(env_val "$src" VERSION)
      if [ "$have" != "$want" ]; then outdated "$2" "repo has $have, latest is $want"; return; fi
      ;;
  esac
  ok "$2"
  if [ -x "$src" ] && [ ! -x "$dst" ]; then warn "$2 is not executable"; fi
}

lock="$target/.harness/lock"
owner_file="$target/.harness/owner.env"
[ -f "$owner_file" ] || owner_file="$target/.cursor/owner.env"
agents=$(env_val "$lock" AGENTS)
stacks=$(env_val "$lock" STACKS)
if [ -f "$lock" ]; then
  [[ "$agents $stacks" =~ ^[A-Za-z0-9_\ -]*$ ]] || { echo ".harness/lock is damaged. Run apply.sh again." >&2; exit 1; }
  # shellcheck disable=SC2034 # read by stage_repo
  STAGE_AGENTS="$agents" STAGE_STACKS="$stacks" STAGE_SKILLS=$(env_val "$lock" SKILLS)
  stage_repo "$work" || { echo "harness-check: cannot read .harness/lock. Run apply.sh again." >&2; exit 1; }
  while IFS=$'\t' read -r class rel extra; do
    check_file "$class" "$rel" "$extra"
  done <"$work/manifest"
elif [ -f "$target/.cursor/.harness-version" ]; then
  outdated "0.5 layout" "version $(tr -d '[:space:]' <"$target/.cursor/.harness-version"). Run: scripts/apply.sh --update <repo-path>. See docs/upgrading.md"
else
  missing ".harness/lock (jt-forge is not installed. Run: scripts/apply.sh <repo-path>)"
fi

if compgen -G "$target/scripts/verify.d/*.sh" >/dev/null; then ok "scripts/verify.d/*.sh"; else missing "scripts/verify.d/*.sh (no checks)"; fi

# Content checks.
if [ -f "$target/AGENTS.md" ]; then
  grep -qE 'Never commit (or push )?to main' "$target/AGENTS.md" || warn "AGENTS.md has no 'Never commit to main' rule"
  ! grep -q '<one line' "$target/AGENTS.md" || warn "AGENTS.md still has template placeholders"
fi
case " $agents " in
  *" claude "*)
    if [ -f "$target/CLAUDE.md" ] && [ ! "$target/CLAUDE.md" -ef "$target/AGENTS.md" ]; then
      grep -qE '(^|[[:space:]])@(\./)?AGENTS\.md' "$target/CLAUDE.md" || warn "CLAUDE.md does not import AGENTS.md. Add the line @AGENTS.md"
    fi
    ;;
esac
case " $agents " in
  *" gemini "*)
    if [ -f "$target/.gemini/settings.json" ]; then
      jq -e '[.context.fileName?] | flatten | index("AGENTS.md") != null' "$target/.gemini/settings.json" >/dev/null 2>&1 ||
        warn ".gemini/settings.json does not list AGENTS.md in context.fileName"
    fi
    ;;
esac
case " $agents " in
  *" antigravity "*)
    # Antigravity silently discards a rule file without a valid trigger.
    for f in "$target"/.agents/rules/*.md; do
      [ -f "$f" ] || continue
      case "$(render_field "$f" trigger)" in
        always_on | model_decision | glob | manual) ;;
        *) warn "${f#"$target"/} has no valid trigger in its frontmatter. Antigravity ignores the file" ;;
      esac
    done
    ;;
esac
if [ -f "$target/.github/CODEOWNERS" ] && grep -q '@OWNER_GITHUB' "$target/.github/CODEOWNERS"; then
  warn "CODEOWNERS still has the @OWNER_GITHUB placeholder"
fi
if [ -f "$owner_file" ]; then
  email=$(env_val "$owner_file" OWNER_EMAIL)
  cfg=$(git -C "$target" config user.email 2>/dev/null || true)
  [ -n "$email" ] || warn "OWNER_EMAIL is empty in ${owner_file#"$target/"}"
  [ -z "$email" ] || [ "$cfg" = "$email" ] || warn "git user.email ('$cfg') is not the repo owner ('$email')"
fi

# Rule size budget (scripts/rule-budget.sh). Long rule files cost context.
while IFS= read -r line; do
  case "$line" in "WARN rule-budget: "*) warn "${line#WARN rule-budget: }" ;; esac
done < <("$HARNESS_ROOT/scripts/rule-budget.sh" "$target" 2>/dev/null || true)

echo ""
echo "harness-check: $bad problem(s), $warns warning(s)"
[ "$bad" -eq 0 ] || exit 1
[ "$strict" -eq 0 ] || [ "$warns" -eq 0 ] || exit 1
exit 0
