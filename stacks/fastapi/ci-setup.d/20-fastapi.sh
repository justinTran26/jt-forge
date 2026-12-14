#!/usr/bin/env bash
# CI setup for the FastAPI app: install uv, then the locked dependencies (with dev tools).
set -euo pipefail
command -v uv >/dev/null 2>&1 || pipx install uv
cd "${BACKEND_DIR:-backend}"
if [ -f uv.lock ]; then uv sync --frozen; else uv sync; fi
