#!/usr/bin/env bash
# Expo / React Native checks. Run by scripts/verify. Set MOBILE_DIR to change the folder.
set -euo pipefail
cd "${MOBILE_DIR:-apps/mobile}"
npx tsc --noEmit
npx expo lint
npx prettier --check .
npm test
if grep -q ' slop' < <(npm run 2>/dev/null); then npm run slop; fi
