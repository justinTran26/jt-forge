#!/usr/bin/env bash
# Size, complexity, and invariant check for the Expo app with ESLint. Run by scripts/verify.
# Warnings only, unless SIZE_STRICT=1 in .cursor/harness.env.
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
strict=$(sed -n "s/^SIZE_STRICT=//p" .cursor/harness.env 2>/dev/null | tail -n 1 || true)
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
probe=$(find . -path ./node_modules -prune -o -type f \( -name '*.ts' -o -name '*.tsx' \) -print 2>/dev/null | head -n 1 || true)
if [ -n "$probe" ] && node_modules/.bin/eslint --print-config "$probe" 2>/dev/null | grep -q '"@typescript-eslint/'; then
  set -- "$@" \
    --rule '@typescript-eslint/no-explicit-any: warn' \
    --rule '@typescript-eslint/no-non-null-assertion: warn' \
    --rule '@typescript-eslint/ban-ts-comment: warn'
fi
[ "$strict" != "1" ] || set -- "$@" --max-warnings 0
node_modules/.bin/eslint "$@"
