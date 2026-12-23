#!/usr/bin/env bash
# Size, complexity, and invariant check for the Expo app with ESLint. Run by scripts/verify.
# Warnings only, unless SIZE_STRICT=1 in .harness/harness.env.
# Limits: 400 lines per file, 70 lines per function, complexity 10, nesting depth 3.
# Invariants: no empty block, no await in a loop. When the ESLint config loads typescript-eslint
# (eslint-config-expo does): no any, no non-null assertion, no @ts-ignore.
# Docs: https://eslint.org/docs/latest/rules/max-lines
#       https://eslint.org/docs/latest/rules/max-lines-per-function
#       https://eslint.org/docs/latest/rules/complexity
#       https://eslint.org/docs/latest/rules/max-depth
#       https://eslint.org/docs/latest/rules/no-empty
#       https://eslint.org/docs/latest/rules/no-await-in-loop
#       https://typescript-eslint.io/rules/no-explicit-any/
#       https://typescript-eslint.io/rules/no-non-null-assertion/
#       https://typescript-eslint.io/rules/ban-ts-comment/
#       https://eslint.org/docs/latest/use/command-line-interface (--rule, --max-warnings)
set -euo pipefail
policy=.harness/harness.env
[ -f "$policy" ] || policy=.cursor/harness.env # version 0.5
strict=$(sed -n "s/^SIZE_STRICT=//p" "$policy" 2>/dev/null | tail -n 1 | tr -d "\"'" || true)
cd "${MOBILE_DIR:-apps/mobile}"
if [ ! -x node_modules/.bin/eslint ]; then
  echo "size: SKIPPED. eslint is not installed."
  exit 0
fi
set -- . --ignore-pattern .dependency-cruiser.cjs \
  --rule 'max-lines: [warn, {max: 400, skipBlankLines: true, skipComments: true}]' \
  --rule 'max-lines-per-function: [warn, {max: 70, skipBlankLines: true, skipComments: true}]' \
  --rule 'complexity: [warn, 10]' \
  --rule 'max-depth: [warn, 3]' \
  --rule 'no-empty: warn' \
  --rule 'no-await-in-loop: warn'
# Add the typescript-eslint rules only if the config loads the plugin. Else ESLint stops with an error.
# Probe non-ignored .ts/.tsx files (excluding .d.ts) so a single ignored file does not disable TS checks.
has_ts=0
seen_cfg=0
checked=0
while IFS= read -r probe; do
  [ -n "$probe" ] || continue
  cfg=$(node_modules/.bin/eslint --print-config "$probe" 2>/dev/null || true)
  [ -n "$cfg" ] || continue
  seen_cfg=1
  if grep -q '"@typescript-eslint/' <<<"$cfg"; then
    has_ts=1
    break
  fi
  checked=$((checked + 1))
  [ "$checked" -lt 10 ] || break
done < <(find . \( -path ./node_modules -o -path ./.expo -o -path ./dist -o -path ./build \) -prune -o -type f \( -name '*.ts' -o -name '*.tsx' \) ! -name '*.d.ts' -print 2>/dev/null | LC_ALL=C sort)
if [ "$has_ts" -eq 1 ]; then
  set -- "$@" \
    --rule '@typescript-eslint/no-explicit-any: warn' \
    --rule '@typescript-eslint/no-non-null-assertion: warn' \
    --rule '@typescript-eslint/ban-ts-comment: warn'
elif [ "$seen_cfg" -eq 1 ]; then
  echo "size: @typescript-eslint not loaded by ESLint config; TypeScript invariant rules skipped." >&2
fi
[ "$strict" != "1" ] || set -- "$@" --max-warnings 0
node_modules/.bin/eslint "$@"
