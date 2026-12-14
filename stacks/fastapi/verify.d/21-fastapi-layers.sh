#!/usr/bin/env bash
# Layer check for the FastAPI app with import-linter. Run by scripts/verify.
# Skips (exit 0) when import-linter is not installed or the root package is not found.
# Install: uv add --dev import-linter
# Docs: https://import-linter.readthedocs.io/en/stable/
set -euo pipefail
cd "${BACKEND_DIR:-backend}"
[ -f .importlinter ] || { echo "layers: no .importlinter. Skipped."; exit 0; }
if [ -x .venv/bin/lint-imports ]; then li=.venv/bin/lint-imports
elif command -v lint-imports >/dev/null 2>&1; then li=lint-imports
else
  echo "layers: SKIPPED. import-linter is not installed. Run: uv add --dev import-linter"
  exit 0
fi
pkg=$(sed -n 's/^root_package *= *//p' .importlinter | head -n 1)
src="."
[ -d "$pkg" ] || src="src"
if [ ! -d "$src/$pkg" ]; then
  echo "layers: SKIPPED. Package '$pkg' not found. Edit root_package in .importlinter."
  exit 0
fi
PYTHONPATH="$src${PYTHONPATH:+:$PYTHONPATH}" "$li" 
