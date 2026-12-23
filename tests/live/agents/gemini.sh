# shellcheck shell=bash
# Live-test driver for Gemini CLI (legacy). tests/live/run.sh sources this file and sets LIVE_BIN.
# Source: https://geminicli.com/docs/cli/headless/ , https://geminicli.com/docs/cli/trusted-folders/
# Confirmed there: -p, --output-format json. With folder trust turned on, a run in a new folder stops with an error.
# Not confirmed in the pages that we read: --approval-mode default, --version.

live_find() { # print <path> TAB <version>
  local p
  p=$(command -v gemini) || return 1
  printf '%s\t%s\n' "$p" "$(cli_version "$p")"
}
live_ready() { :; } # the runner reads the error of the first session.
live_run() { # live_run <repo> <prompt> <out-file>
  cd "$1" || return 1
  "$LIVE_BIN" -p "$2" --output-format json --approval-mode default >"$3" 2>&1
}
live_hint() { echo "The CLI denied the call itself, or the model refused, or the hooks did not run."; }
