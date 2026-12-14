#!/usr/bin/env bash
# FastAPI checks. Run by scripts/verify. Set BACKEND_DIR to change the folder.
set -euo pipefail
cd "${BACKEND_DIR:-backend}"
ruff check .
pytest
