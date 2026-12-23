#!/usr/bin/env bash
# Size, complexity, and invariant check for the FastAPI app. Run by scripts/verify.
# Ruff: C901 (complexity 10), PLR0915 (50 statements per function; ruff has no line count per function),
# ANN401 (no Any), PGH003 (no bare "type: ignore"), E722 (no bare except), S110 (no "except: pass").
# Also a file-length check (400 lines).
# Warnings only, unless SIZE_STRICT=1 in .harness/harness.env.
# Docs: https://docs.astral.sh/ruff/rules/complex-structure/
#       https://docs.astral.sh/ruff/rules/too-many-statements/
#       https://docs.astral.sh/ruff/rules/any-type/
#       https://docs.astral.sh/ruff/rules/blanket-type-ignore/
#       https://docs.astral.sh/ruff/rules/bare-except/
#       https://docs.astral.sh/ruff/rules/try-except-pass/
#       https://docs.astral.sh/ruff/configuration/ (--config overrides)
set -euo pipefail
top=$(pwd)
policy=.harness/harness.env
[ -f "$policy" ] || policy=.cursor/harness.env # version 0.5
strict=$(sed -n "s/^SIZE_STRICT=//p" "$policy" 2>/dev/null | tail -n 1 | tr -d "\"'" || true)
cd "${BACKEND_DIR:-backend}"
if [ -x .venv/bin/ruff ]; then ruff=.venv/bin/ruff
elif command -v ruff >/dev/null 2>&1; then ruff=ruff
else ruff=""; fi
if [ -n "$ruff" ]; then
  set -- check . --select C901,PLR0915,ANN401,PGH003,E722,S110 --config 'lint.mccabe.max-complexity = 10'
  [ "$strict" = "1" ] || set -- "$@" --exit-zero
  "$ruff" "$@"
else
  echo "size: ruff is not installed. Complexity check skipped."
fi
if [ "$strict" = "1" ]; then
  bash "$top/scripts/file-length.sh" --strict --max 400 . py
else
  bash "$top/scripts/file-length.sh" --max 400 . py
fi
