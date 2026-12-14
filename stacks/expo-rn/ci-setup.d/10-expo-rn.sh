#!/usr/bin/env bash
# CI setup for the Expo app: install the exact dependencies from the lock file.
set -euo pipefail
cd "${MOBILE_DIR:-apps/mobile}"
npm ci
