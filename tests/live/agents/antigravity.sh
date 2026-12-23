# shellcheck shell=bash
# Live-test driver for Antigravity (the agy CLI). tests/live/run.sh sources this file and sets LIVE_BIN.
# Source: https://antigravity.google/docs/cli/headless.md , https://antigravity.google/docs/workspace-trust
# Confirmed there: -p, --output-format json, --print-timeout. There is no flag for the folder.
# A tool call that needs an approval is denied, and the exit code is still 0.
# Not confirmed: "agy --version" (the help text does not list it; without it the version is "unknown"),
# and if -p runs the hooks of a folder without trust.

live_find() { # print <path> TAB <version>
  local p
  p=$(command -v agy) || return 1
  printf '%s\t%s\n' "$p" "$(cli_version "$p")"
}
live_ready() { :; } # no documented status command. The runner reads the error of the first session.
live_run() { # live_run <repo> <prompt> <out-file>
  cd "$1" || return 1
  "$LIVE_BIN" -p "$2" --output-format json --print-timeout 3m >"$3" 2>&1
}
live_hint() { echo "The folder has no trust, or print mode denied the call, or the model refused."; }
