#!/usr/bin/env bash
# Warn when a commit is not authored by the repo owner.
# The owner identity comes from .harness/owner.env, else .cursor/owner.env (OWNER_NAME, OWNER_EMAIL).
#
# Usage: scripts/check-author.sh [--config-only] [--strict] [<rev-range>]
#   --config-only  check only the local git identity (used by pre-commit)
#   --strict       exit 1 when there is a warning (default: warn and exit 0)
#   <rev-range>    commits to check. Default: origin/main..HEAD, or the last commit.
set -u

strict=0
config_only=0
range=""
for a in "$@"; do
  case "$a" in
    --strict) strict=1 ;;
    --config-only) config_only=1 ;;
    -h | --help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *) range="$a" ;;
  esac
done

top=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "check-author: not a git repo" >&2
  exit 0
}
owner_file="$top/.harness/owner.env"
[ -f "$owner_file" ] || owner_file="$top/.cursor/owner.env" # version 0.5
if [ ! -f "$owner_file" ]; then
  echo "check-author: no .harness/owner.env. Skipping."
  exit 0
fi
# owner_val <KEY>: read KEY=value as data. The file is never executed.
owner_val() { sed -n "s/^$1=//p" "$owner_file" | tail -n 1 | sed -e "s/^[\"']//" -e "s/[\"']\$//"; }
OWNER_NAME=$(owner_val OWNER_NAME)
OWNER_EMAIL=$(owner_val OWNER_EMAIL)
if [ -z "$OWNER_EMAIL" ]; then
  echo "check-author: OWNER_EMAIL is empty in ${owner_file#"$top/"}. Skipping."
  exit 0
fi

warned=0
warn() {
  warned=1
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::warning::$*"
  else
    echo "WARNING: $*" >&2
  fi
}

# 1. Local git identity (skip in CI: the runner has no identity).
if [ -z "${GITHUB_ACTIONS:-}" ]; then
  cfg_email=$(git config user.email 2>/dev/null || true)
  cfg_name=$(git config user.name 2>/dev/null || true)
  [ "$cfg_email" = "$OWNER_EMAIL" ] || warn "git user.email is '$cfg_email'. The repo owner is '$OWNER_EMAIL'. Run: git config user.email $OWNER_EMAIL"
  [ -z "$OWNER_NAME" ] || [ "$cfg_name" = "$OWNER_NAME" ] || warn "git user.name is '$cfg_name'. The repo owner is '$OWNER_NAME'. Run: git config user.name $OWNER_NAME"
fi

# 2. Commits in range.
if [ "$config_only" -eq 0 ]; then
  if [ -z "$range" ]; then
    if git rev-parse --verify -q origin/main >/dev/null; then
      range="origin/main..HEAD"
    else
      range="HEAD~1..HEAD"
    fi
  fi
  tools='claude|anthropic|antigravity|gemini|grok|cursor'
  bot_re="$tools|\\[bot\\]|bot@|agent"
  byline_re="^[^a-z]*(generated|made|created|written)[ -](with|by):?[^a-z]+($tools)"
  while IFS=$'\t' read -r sha an ae cn ce; do
    [ -n "$sha" ] || continue
    [ "$ae" = "$OWNER_EMAIL" ] || warn "commit $sha: author is '$an <$ae>'. It must be '$OWNER_EMAIL'."
    if [ "$ce" != "$OWNER_EMAIL" ] && [ "$ce" != "noreply@github.com" ]; then
      warn "commit $sha: committer is '$cn <$ce>'. It must be '$OWNER_EMAIL'."
    fi
    # The owner can have a name that looks like a tool. Look only at other names.
    who=""
    for v in "$an" "$ae" "$cn" "$ce"; do
      [ "$v" = "$OWNER_NAME" ] || [ "$v" = "$OWNER_EMAIL" ] || who="$who $v"
    done
    if printf '%s' "$who" | grep -Eiq "$bot_re"; then
      warn "commit $sha: author or committer looks like a tool or bot."
    fi
    if git show -s --format=%B "$sha" | grep -Eiq "^co-authored-by:.*($bot_re)"; then
      warn "commit $sha: has a tool Co-authored-by line."
    fi
    if git show -s --format=%B "$sha" | grep -Eiq "$byline_re"; then
      warn "commit $sha: has a tool byline."
    fi
  done < <(git log --format='%h%x09%an%x09%ae%x09%cn%x09%ce' "$range" 2>/dev/null)
fi

if [ "$warned" -eq 0 ]; then
  echo "check-author: OK"
  exit 0
fi
[ "$strict" -eq 0 ] || exit 1
exit 0
