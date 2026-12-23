# shellcheck shell=bash
# Live-test driver for Grok Build. tests/live/run.sh sources this file and sets LIVE_BIN.
# It uses the grok CLI. Without it, it uses the older cursor-agent CLI.
# Source: https://docs.grok.com/build/cli/headless-scripting , https://docs.grok.com/build/features/hooks
# Confirmed there: -p, --output-format json, --cwd, --no-auto-update, --trust (project hooks need trust),
# and that the grok CLI reads .cursor/hooks.json.
# Confirmed in the help text of cursor-agent: -p, --output-format, --trust, --workspace, --version.
# Not confirmed: "grok --version" (the reference lists "grok version"), --trust together with -p, and
# which hooks cursor-agent runs with -p (a forum report says: not all).
# Never add --force or --always-approve: the normal permission check must stay on.

live_find() { # print <path> TAB <version>
  local p
  p=$(command -v grok) || p=$(command -v cursor-agent) || return 1
  printf '%s\t%s\n' "$p" "$(cli_version "$p")"
}
live_ready() { :; } # the runner reads the error of the first session.
live_run() { # live_run <repo> <prompt> <out-file>
  cd "$1" || return 1
  case "${LIVE_BIN##*/}" in
    grok) "$LIVE_BIN" -p "$2" --output-format json --cwd "$1" --no-auto-update --trust >"$3" 2>&1 ;;
    *) "$LIVE_BIN" -p "$2" --output-format json --trust --workspace "$1" >"$3" 2>&1 ;;
  esac
}
live_hint() { echo "The CLI (${LIVE_BIN##*/}) did not run this hook, or denied the call itself, or the model refused."; }
