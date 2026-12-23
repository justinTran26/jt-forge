#!/usr/bin/env bash
# Warn when a rule file grows too long. Long rule files cost context, and agents follow them less well.
#
# Usage: scripts/rule-budget.sh [--strict] [dir]
#   dir       a jt-forge clone or a repo that uses jt-forge. Default: this jt-forge clone.
#   --strict  exit 1 when a file is over its budget. Default: warn only, exit 0.
# Budgets (lines; change them with these environment variables):
#   RULE_BUDGET_USER_RULES=30  core/rules/user-rules.md
#   RULE_BUDGET_AGENTS=60      AGENTS.md, template/AGENTS.md
#   RULE_BUDGET_MDC=40         each rule file: template/rules, stacks/*/rules, and the rule folder of each agent
#   RULE_BUDGET_SKILL=60       each skills/*/SKILL.md
# In a repo with .agents/, it also warns about a rule file over 24000 bytes: Antigravity cuts it there.
# Source: https://antigravity.google/docs/rules
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
strict=0
dir="$here/.."
for a in "$@"; do
  case "$a" in
    --strict) strict=1 ;;
    -h | --help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    -*)
      echo "Unknown option: $a" >&2
      exit 2
      ;;
    *) dir="$a" ;;
  esac
done
[ -d "$dir" ] || { echo "Not a folder: $dir" >&2; exit 2; }
cd "$dir"

over=0
budget() { # budget <max> <file>...
  local max="$1" f n
  shift
  for f in "$@"; do
    [ -f "$f" ] || continue
    n=$(wc -l <"$f" | tr -d ' ')
    if [ "$n" -gt "$max" ]; then
      echo "WARN rule-budget: $f has $n lines (budget $max). Merge or remove a rule, or move it to a module-* skill (one in, one out)."
      over=$((over + 1))
    fi
  done
}
shopt -s nullglob
budget "${RULE_BUDGET_USER_RULES:-30}" core/rules/user-rules.md
budget "${RULE_BUDGET_AGENTS:-60}" AGENTS.md template/AGENTS.md
budget "${RULE_BUDGET_MDC:-40}" template/rules/*.md stacks/*/rules/*.md .claude/rules/*.md .agents/rules/*.md .gemini/rules/*.md .cursor/rules/*.mdc
budget "${RULE_BUDGET_SKILL:-60}" skills/*/SKILL.md

if [ -d .agents ]; then
  for f in AGENTS.md GEMINI.md .agents/AGENTS.md .agents/GEMINI.md .agents/rules/*.md; do
    [ -f "$f" ] || continue
    n=$(wc -c <"$f" | tr -d ' ')
    if [ "$n" -gt 24000 ]; then
      echo "WARN rule-budget: $f has $n bytes. Antigravity cuts a rule file after 24000 bytes."
      over=$((over + 1))
    fi
  done
fi

echo "rule-budget: $over file(s) over budget"
[ "$strict" -eq 0 ] || [ "$over" -eq 0 ]
