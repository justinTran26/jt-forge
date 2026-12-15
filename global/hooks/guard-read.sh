#!/usr/bin/env bash
# jt-forge hook for beforeReadFile: block the agent from reading secret files.
# Input  (stdin JSON): {"file_path": "<absolute path>", "content": "...", "attachments": [...]}
# Output (stdout JSON): {"permission": "allow|deny", "user_message": "..."}
# Source: https://docs.grok.com/build/agents-window/hooks (beforeReadFile)
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=_lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/_lib.sh"

read_input
path=$(jqr '.file_path // ""')
name=$(basename -- "$path")

blocked=0
case "$name" in
  .env.example | .env.sample | .env.template) ;;
  .env | .env.* | *.pem | *.key | id_rsa | id_rsa.* | id_ed25519 | id_ed25519.* | *.p8 | *.p12 | *.jks | *.mobileprovision | credentials.json | secrets.json | *.keystore)
    blocked=1
    ;;
esac

if [ "$blocked" -eq 1 ]; then
  log_event "$(project_dir)" guard-read "tried to read a secret file" "$name"
  jq -n --arg n "$name" '{permission:"deny", user_message:("Blocked: the agent tried to read a secret file ("+$n+").")}'
else
  jq -n '{permission:"allow"}'
fi
