#!/usr/bin/env bash
# Check the output shape of scripts/bench.sh. The numbers are not checked.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
out=$("$root/scripts/bench.sh" --runs 2)
check "exit 0" 0 "$?"
check "one line for each agent, hook, and kind" 16 \
  "$(grep -cE '^(claude|antigravity|grok|gemini) +guard-(shell|read) +(normal|denied) .* [0-9.]+ +([0-9.]+|-)$' <<<"$out")"
check "text size with an estimate of the tokens" 1 "$(grep -cE '^about [1-9][0-9]* tokens \(estimate' <<<"$out")"
json=$("$root/scripts/bench.sh" --runs 1 --json)
check "--json: exit 0" 0 "$?"
check "--json: 16 results with a number" "1 16" "$(jq -r '"\(.runs) \([.guards[] | select(.median_ms | type == "number")] | length)"' <<<"$json")"
check "--json: tokens are bytes divided by 4" true "$(jq '.always_on_text | .tokens_estimate == (.bytes / 4 | floor) and .bytes > 0' <<<"$json")"
check "--json: AGENTS.md and the two always-on rules" 3 "$(jq '.always_on_text.files | length' <<<"$json")"
"$root/scripts/bench.sh" --runs 0 >/dev/null 2>&1
check "--runs 0: exit 2" 2 "$?"
finish
