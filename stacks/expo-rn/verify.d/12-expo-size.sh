#!/usr/bin/env bash
# Size and complexity check for the Expo app with ESLint core rules. Run by scripts/verify.
# Warnings only, unless SIZE_STRICT=1 in .cursor/harness.env.
# Limits: 400 lines per file, 80 lines per function, cyclomatic complexity 10.
# Docs: https://eslint.org/docs/latest/rules/max-lines
#       https://eslint.org/docs/latest/rules/max-lines-per-function
#       https://eslint.org/docs/latest/rules/complexity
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
  --rule 'max-lines-per-function: [warn, {max: 80, skipBlankLines: true, skipComments: true}]' \
  --rule 'complexity: [warn, 10]'
[ "$strict" != "1" ] || set -- "$@" --max-warnings 0
node_modules/.bin/eslint "$@"
