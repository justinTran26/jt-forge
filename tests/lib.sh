# shellcheck shell=bash
# Tiny test helpers. Sourced by the test scripts.
pass=0
fail=0
check() { # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then
    pass=$((pass + 1))
    echo "PASS  $1"
  else
    fail=$((fail + 1))
    echo "FAIL  $1 (expected '$2', got '$3')"
  fi
}
finish() {
  echo "--- $pass passed, $fail failed"
  [ "$fail" -eq 0 ]
}
