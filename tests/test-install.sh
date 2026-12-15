#!/usr/bin/env bash
# Run install-global.sh against a fake HOME: dry-run, install, re-run, uninstall.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
inst="$root/scripts/install-global.sh"

snap() { (cd "$1" && find . -type f -exec sha256sum {} + 2>/dev/null | sort | sha256sum | cut -d' ' -f1); }

# ----- Case A: user already has hooks.json and mcp.json -----
fh=$(mktemp -d)
trap 'rm -rf "$fh" "$fh2"' EXIT
fh2=""
mkdir -p "$fh/.cursor"
echo '{"version":1,"hooks":{}}' >"$fh/.cursor/hooks.json"
echo '{"mcpServers":{"mine":{"url":"https://example.com/mcp"}}}' >"$fh/.cursor/mcp.json"
orig_hooks=$(sha256sum "$fh/.cursor/hooks.json" | cut -d' ' -f1)
orig_mcp=$(sha256sum "$fh/.cursor/mcp.json" | cut -d' ' -f1)
before=$(snap "$fh")

HOME="$fh" "$inst" --dry-run >"$fh.dry.log" 2>&1
check "dry-run exit 0" "0" "$?"
check "dry-run changes nothing" "$before" "$(snap "$fh")"
check "dry-run mentions update hooks.json" "1" "$(grep -c 'update   hooks.json' "$fh.dry.log")"

HOME="$fh" "$inst" >"$fh.run1.log" 2>&1
check "install exit 0" "0" "$?"
check "hooks.json replaced" "no" "$([ "$(sha256sum "$fh/.cursor/hooks.json" | cut -d' ' -f1)" = "$orig_hooks" ] && echo yes || echo no)"
check "mcp.json untouched" "$orig_mcp" "$(sha256sum "$fh/.cursor/mcp.json" | cut -d' ' -f1)"
check "guard hook installed + executable" "yes" "$([ -x "$fh/.cursor/hooks/guard-shell.sh" ] && echo yes || echo no)"
check "skills installed" "yes" "$([ -f "$fh/.cursor/skills/verify/SKILL.md" ] && echo yes || echo no)"
check "user-rules.md not installed" "no" "$([ -e "$fh/.cursor/user-rules.md" ] && echo yes || echo no)"
check "backup of old hooks.json exists" "1" "$(find "$fh/.cursor/.jt-forge/backup" -name hooks.json | wc -l | tr -d ' ')"

after1=$(snap "$fh")
HOME="$fh" "$inst" >"$fh.run2.log" 2>&1
check "re-run exit 0" "0" "$?"
check "re-run changes nothing (idempotent)" "$after1" "$(snap "$fh")"
check "re-run reports no update/install" "0" "$(grep -cE '^(update|install) ' "$fh.run2.log")"

HOME="$fh" "$inst" --uninstall --dry-run >"$fh.undry.log" 2>&1
check "uninstall dry-run changes nothing" "$after1" "$(snap "$fh")"

HOME="$fh" "$inst" --uninstall >"$fh.un.log" 2>&1
check "uninstall exit 0" "0" "$?"
check "hooks.json restored" "$orig_hooks" "$(sha256sum "$fh/.cursor/hooks.json" | cut -d' ' -f1)"
check "mcp.json still untouched" "$orig_mcp" "$(sha256sum "$fh/.cursor/mcp.json" | cut -d' ' -f1)"
check "guard hook removed" "no" "$([ -e "$fh/.cursor/hooks/guard-shell.sh" ] && echo yes || echo no)"
check "empty hooks dir removed" "no" "$([ -d "$fh/.cursor/hooks" ] && echo yes || echo no)"
check "skills removed" "no" "$([ -d "$fh/.cursor/skills" ] && echo yes || echo no)"
check "manifest removed" "no" "$([ -f "$fh/.cursor/.jt-forge/manifest" ] && echo yes || echo no)"

# ----- Case A2: the new files install, and the hooks.json commands exist -----
fh3=$(mktemp -d)
HOME="$fh3" "$inst" >/dev/null 2>&1
check "installed: hooks/_lib.sh" "yes" "$([ -f "$fh3/.cursor/hooks/_lib.sh" ] && echo yes || echo no)"
check "installed: agents/plan-reviewer.md" "yes" "$([ -f "$fh3/.cursor/agents/plan-reviewer.md" ] && echo yes || echo no)"
check "installed: agents/diff-reviewer.md" "yes" "$([ -f "$fh3/.cursor/agents/diff-reviewer.md" ] && echo yes || echo no)"
check "installed: skills compound + plan-review" "yes" "$([ -f "$fh3/.cursor/skills/compound/SKILL.md" ] && [ -f "$fh3/.cursor/skills/plan-review/SKILL.md" ] && echo yes || echo no)"
for f in hooks/tdd-guard.sh hooks/quality-on-edit.sh hooks/guard-read.sh hooks/pre-compact-wip.sh hooks/session-start.sh hooks/stop-verify.sh bin/trash; do
  check "installed + executable: $f" "yes" "$([ -x "$fh3/.cursor/$f" ] && echo yes || echo no)"
done
check "global hooks.json: every command exists" "0" "$(jq -r '.hooks[][].command' "$fh3/.cursor/hooks.json" | while read -r c; do [ -x "$fh3/.cursor/$c" ] || echo miss; done | wc -l | tr -d ' ')"
HOME="$fh3" "$inst" --uninstall >/dev/null 2>&1
check "A2 uninstall leaves no installed files" "0" "$(find "$fh3/.cursor" -type f ! -path '*/.jt-forge/backup/*' | wc -l | tr -d ' ')"

# ----- Case B: clean HOME -----
fh2=$(mktemp -d)
HOME="$fh2" "$inst" >/dev/null 2>&1
check "clean install: mcp.json installed" "yes" "$([ -f "$fh2/.cursor/mcp.json" ] && echo yes || echo no)"
check "clean install: mcp.json has no literal token" "0" "$(grep -cE 'ghp_|github_pat_|Bearer [A-Za-z0-9]{20,}' "$fh2/.cursor/mcp.json")"
check "clean install: mcp.json reads env var" "1" "$(grep -c 'env:GITHUB_MCP_TOKEN' "$fh2/.cursor/mcp.json")"
HOME="$fh2" "$inst" --uninstall >/dev/null 2>&1
left=$(find "$fh2/.cursor" -type f ! -path '*/.jt-forge/backup/*' | wc -l | tr -d ' ')
check "clean uninstall leaves no installed files" "0" "$left"

finish
