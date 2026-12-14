#!/usr/bin/env bash
# Layer check for the Expo app with dependency-cruiser. Run by scripts/verify.
# Skips (exit 0) when dependency-cruiser is not installed. Install: npm install --save-dev dependency-cruiser
# Docs: https://github.com/sverweij/dependency-cruiser/blob/main/doc/cli.md
set -euo pipefail
cd "${MOBILE_DIR:-apps/mobile}"
[ -f .dependency-cruiser.cjs ] || { echo "layers: no .dependency-cruiser.cjs. Skipped."; exit 0; }
if [ ! -x node_modules/.bin/depcruise ]; then
  echo "layers: SKIPPED. dependency-cruiser is not installed. Run: npm install --save-dev dependency-cruiser"
  exit 0
fi
dirs=""
for d in app src components screens hooks services data db api storage; do
  [ ! -d "$d" ] || dirs="$dirs $d"
done
[ -n "$dirs" ] || { echo "layers: no source folders. Skipped."; exit 0; }
set -- --config .dependency-cruiser.cjs
[ ! -f tsconfig.json ] || set -- "$@" --ts-config tsconfig.json
# shellcheck disable=SC2086 # split the folder list on purpose
node_modules/.bin/depcruise "$@" $dirs
