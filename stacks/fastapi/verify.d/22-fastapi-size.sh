#!/usr/bin/env bash
# Size and complexity check for the FastAPI app. Run by scripts/verify.
# Ruff mccabe (C901, max complexity 10) and a file-length check (400 lines).
# Warnings only, unless SIZE_STRICT=1 in .cursor/harness.env.
# Docs: https://docs.astral.sh/ruff/rules/complex-structure/
#       https://docs.astral.sh/ruff/configuration/ (--config overrides)
set -euo pipefail
top=$(pwd)
strict=$(sed -n "s/^SIZE_STRICT=//p" .cursor/harness.env 2>/dev/null | tail -n 1 || true)
cd "${BACKEND_DIR:-backend}"
if [ -x .venv/bin/ruff ]; then ruff=.venv/bin/ruff
elif command -v ruff >/dev/null 2>&1; then ruff=ruff
else ruff=""; fi
if [ -n "$ruff" ]; then
  set -- check . --select C901 --config 'lint.mccabe.max-complexity = 10'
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
