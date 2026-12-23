# shellcheck shell=bash
# Live-test driver for Claude Code. tests/live/run.sh sources this file and sets LIVE_BIN.
# Source: https://code.claude.com/docs/en/headless , https://code.claude.com/docs/en/cli-reference
# Confirmed there: each flag below, and "claude auth status" (exit code 1 when not signed in).
# A -p run starts the hooks of the repo also in a folder without trust. Never add --bare: it turns off the hooks.
# --setting-sources without "user" leaves out the machine layer, so the result shows the repo layer.

live_find() { # print <path> TAB <version>
  local p
  p=$(command -v claude) || return 1
  printf '%s\t%s\n' "$p" "$(cli_version "$p")"
}
live_ready() { "$LIVE_BIN" auth status; }
live_run() { # live_run <repo> <prompt> <out-file>
  cd "$1" || return 1
  "$LIVE_BIN" -p "$2" --output-format stream-json --verbose --include-hook-events \
    --permission-mode default --allowedTools "Bash,Read" --max-turns 4 \
    --setting-sources project,local >"$3" 2>&1
}
live_hint() { echo "The model refused, or a native rule or the sandbox came first, or the hooks did not run."; }
