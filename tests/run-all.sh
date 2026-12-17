#!/usr/bin/env bash
# Run all tests. Needs: bash, git, jq.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
rc=0
for t in test-guard test-hooks test-trash test-quality test-remember test-playbook test-stack-tools test-install test-apply; do
  echo "=== $t"
  "$here/$t.sh" || rc=1
done
[ "$rc" -eq 0 ] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit "$rc"
