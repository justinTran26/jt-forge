#!/usr/bin/env bash
# Run install-global.sh against a fake HOME: dry-run, install, re-run, uninstall, for each agent.
# No test reads or writes the real home folder.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
yes_no() { if "$@"; then echo yes; else echo no; fi; }
inst() { # inst <home> [<option>...]
  local home="$1"
  shift
  HOME="$home" "$root/scripts/install-global.sh" "$@" 2>&1
}
rc() { "$@" >/dev/null 2>&1; echo $?; }
snap() { # snap <folder>: a checksum of all files (names and content)
  find "$1" -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$(cksum <"$f")" "$f"; done | cksum
}
left() { find "$1" -type f ! -path '*/backup/*' | wc -l | tr -d ' '; } # files that are not backups
# decision <agent> <home>: run the guard command of the installed wiring with a force push.
decision() {
  local cmd in c="git push --force"
  case "$1" in
    claude)
      cmd=$(jq -r '.hooks.PreToolUse[].hooks[].command | select(contains("guard-shell"))' "$2/.claude/settings.json")
      in=$(jq -n --arg c "$c" '{hook_event_name:"PreToolUse",tool_input:{command:$c},cwd:"."}')
      ;;
    gemini)
      cmd=$(jq -r '.hooks.BeforeTool[].hooks[].command | select(contains("guard-shell"))' "$2/.gemini/settings.json")
      in=$(jq -n --arg c "$c" '{hook_event_name:"BeforeTool",tool_input:{command:$c},cwd:"."}')
      ;;
    antigravity)
      cmd=$(jq -r '.["jt-forge"].PreToolUse[].hooks[].command | select(contains("guard-shell"))' "$2/.gemini/config/hooks.json")
      in=$(jq -n --arg c "$c" '{hookEventName:"PreToolUse",toolCall:{name:"run_command",args:{CommandLine:$c}},cwd:"."}')
      ;;
    grok)
      cmd=$(jq -r '.hooks.beforeShellExecution[].command' "$2/.cursor/hooks.json")
      in=$(jq -n --arg c "$c" '{hook_event_name:"beforeShellExecution",command:$c,cwd:"."}')
      ;;
  esac
  # Not in this repo: a deny logs an event in the git folder of the current project.
  printf '%s' "$in" | (cd "$2" && HOME="$2" sh -c "$cmd") | jq -r '.hookSpecificOutput.permissionDecision // .decision // .permission'
}

# ---------- arguments ----------
h="$tmp/none"
mkdir -p "$h"
check "unknown option -> exit 2" 2 "$(rc inst "$h" --nope)"
check "unknown agent -> exit 2" 2 "$(rc inst "$h" --agent codex)"
check "--agent without a value -> exit 2" 2 "$(rc inst "$h" --agent)"
check "no agent found -> exit 1" 1 "$(rc inst "$h")"
check "no agent found: installs nothing" 0 "$(left "$h")"
check "relative HARNESS_HOME -> exit 2" 2 "$(HARNESS_HOME=x rc inst "$h" --agent claude)"
check "uninstall with nothing installed -> exit 0" 0 "$(rc inst "$h" --uninstall)"

# ---------- a home with user settings for claude, gemini, and grok. The path has a space. ----------
h="$tmp/my home"
mkdir -p "$h/.claude" "$h/.gemini" "$h/.cursor"
cat >"$h/.claude/settings.json" <<'EOF'
{"model": "opus", "permissions": {"allow": ["Bash(make *)"], "defaultMode": "plan"},
 "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "echo mine"}]}]}}
EOF
echo '{"theme": "Dracula", "context": {"fileName": "NOTES.md"}}' >"$h/.gemini/settings.json"
echo "my gemini memory" >"$h/.gemini/GEMINI.md"
echo '{"version":1,"hooks":{}}' >"$h/.cursor/hooks.json"
echo '{"mcpServers":{"mine":{"url":"https://example.com/mcp"}}}' >"$h/.cursor/mcp.json"
chmod 600 "$h/.claude/settings.json"
cp -Rp "$h" "$tmp/orig"
same_as_orig() { cmp -s "$tmp/orig/$1" "$h/$1"; }
before=$(snap "$h")

out=$(inst "$h" --dry-run)
check "dry-run exit 0" 0 "$?"
check "dry-run changes nothing" "$before" "$(snap "$h")"
check "dry-run: plan for hooks.json" 1 "$(grep -c 'update   .cursor/hooks.json' <<<"$out")"
check "dry-run: plan for the settings" 2 "$(grep -c 'merge    .*settings.json' <<<"$out")"

out=$(inst "$h")
check "install exit 0" 0 "$?"
check "hooks are in ~/.harness" yes "$(yes_no test -x "$h/.harness/hooks/run")"
check "trash is executable" yes "$(yes_no test -x "$h/.harness/bin/trash")"
check "usage-report is executable" yes "$(yes_no test -x "$h/.harness/bin/usage-report")"
for f in .claude/rules/jt-forge.md .claude/skills/verify/SKILL.md .claude/agents/plan-reviewer.md \
  .gemini/jt-forge-rules.md .gemini/policies/jt-forge.toml .gemini/skills/compound/SKILL.md .gemini/agents/diff-reviewer.md \
  .cursor/permissions.json .cursor/sandbox.json .cursor/skills/plan-review/SKILL.md .cursor/agents/plan-reviewer.md; do
  check "installed: $f" yes "$(yes_no test -f "$h/$f")"
done
check "claude: user keys stay" "opus plan" "$(jq -r '"\(.model) \(.permissions.defaultMode)"' "$h/.claude/settings.json")"
check "claude: user hook stays" 1 "$(jq '[.hooks.Stop[].hooks[] | select(.command == "echo mine")] | length' "$h/.claude/settings.json")"
check "claude: user permission stays, ours is added" "true true" "$(jq -r '.permissions.allow | "\(index("Bash(make *)") != null) \(index("Bash(git status *)") != null)"' "$h/.claude/settings.json")"
check "claude: file mode stays" "-rw-------" "$(find "$h/.claude/settings.json" -exec ls -l {} \; | cut -c1-10)"
check "gemini: user keys stay" "Dracula true" "$(jq -r '"\(.theme) \(.context.fileName | index("NOTES.md") != null)"' "$h/.gemini/settings.json")"
check "gemini: user memory stays, import is added" "1 1" "$(grep -c 'my gemini memory' "$h/.gemini/GEMINI.md") $(grep -cx '@./jt-forge-rules.md' "$h/.gemini/GEMINI.md")"
check "grok: mcp.json untouched" yes "$(yes_no same_as_orig .cursor/mcp.json)"
check "grok: prints the path of the user rules" yes "$(yes_no grep -qF "$root/core/rules/user-rules.md" <<<"$out")"
check "grok: user rules are not a file" no "$(yes_no test -e "$h/.cursor/user-rules.md")"
check "backup of hooks.json" 1 "$(find "$h/.harness/state/backup" -name hooks.json | wc -l | tr -d ' ')"
check "backup of the settings" 2 "$(find "$h/.harness/state/backup" -name settings.json | wc -l | tr -d ' ')"
check "state folder is private" "drwx------" "$(find "$h/.harness/state" -maxdepth 0 -exec ls -ld {} \; | cut -c1-10)"
for a in claude gemini grok; do
  check "$a: installed wiring denies a force push" deny "$(decision "$a" "$h")"
done

after=$(snap "$h")
out=$(inst "$h")
check "re-run exit 0" 0 "$?"
check "re-run changes nothing" "$after" "$(snap "$h")"
check "re-run reports no change" 0 "$(grep -cE '^(update|install|merge|block|remove) ' <<<"$out")"
inst "$h" --uninstall --dry-run >/dev/null
check "uninstall dry-run changes nothing" "$after" "$(snap "$h")"

# uninstall one agent: the others keep working
inst "$h" --agent claude --uninstall >/dev/null
check "uninstall claude: exit 0" 0 "$?"
check "uninstall claude: settings are the user's again" yes "$(yes_no same_as_orig .claude/settings.json)"
check "uninstall claude: skills removed" no "$(yes_no test -e "$h/.claude/skills")"
check "uninstall claude: hooks stay for the others" deny "$(decision gemini "$h")"

out=$(inst "$h" --uninstall)
check "uninstall exit 0" 0 "$?"
for f in .claude/settings.json .gemini/settings.json .gemini/GEMINI.md .cursor/hooks.json .cursor/mcp.json; do
  check "uninstall gives back $f" yes "$(yes_no same_as_orig "$f")"
done
check "uninstall removes the hooks" no "$(yes_no test -e "$h/.harness/hooks")"
check "uninstall removes the manifest" no "$(yes_no test -e "$h/.harness/state/manifest")"
check "uninstall leaves only the user's 5 files" 5 "$(left "$h")"

# ---------- changes after the install survive the uninstall ----------
inst "$h" >/dev/null
jq '.later = 1 | .permissions.allow += ["Bash(late *)"]' "$h/.claude/settings.json" >"$tmp/j" && cat "$tmp/j" >"$h/.claude/settings.json"
echo "later note" >>"$h/.gemini/GEMINI.md"
echo "# my edit" >>"$h/.claude/rules/jt-forge.md"
inst "$h" --uninstall >/dev/null
check "later keys stay" '1 ["Bash(make *)","Bash(late *)"]' "$(jq -r '"\(.later) \(.permissions.allow | tojson)"' "$h/.claude/settings.json")"
check "our hooks are gone" 0 "$(grep -c 'hooks/run' "$h/.claude/settings.json")"
check "later text stays, our block is gone" "my gemini memory later note" "$(grep . "$h/.gemini/GEMINI.md" | tr '\n' ' ' | sed 's/ $//')"
check "an edited file is saved before removal" yes "$(yes_no grep -rq '^# my edit' "$h/.harness/state/backup")"

# ---------- clean homes, one agent each ----------
for a in claude antigravity gemini grok all; do
  h="$tmp/clean-$a"
  mkdir -p "$h"
  inst "$h" --agent "$a" >/dev/null
  check "clean $a: exit 0" 0 "$?"
  case "$a" in all) list="claude antigravity gemini grok" want=".claude .cursor .gemini" ;; claude) list=$a want=.claude ;; gemini | antigravity) list=$a want=.gemini ;; *) list=$a want=.cursor ;; esac
  have=$(cd "$h" && find . -maxdepth 1 -name '.?*' ! -name .harness | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')
  check "clean $a: only its folders" "$want" "$have"
  for x in $list; do check "clean $a: $x guard denies" deny "$(decision "$x" "$h")"; done
  inst "$h" --uninstall >/dev/null
  check "clean $a: uninstall leaves no files" 0 "$(left "$h")"
done
h="$tmp/clean-mcp"
mkdir -p "$h/.cursor"
inst "$h" >/dev/null
check "clean grok: mcp.json has no literal token" 0 "$(grep -cE 'ghp_|github_pat_|Bearer [A-Za-z0-9]{20,}' "$h/.cursor/mcp.json")"
check "clean grok: mcp.json reads env var" 1 "$(grep -c 'env:GITHUB_MCP_TOKEN' "$h/.cursor/mcp.json")"
echo '{"mcpServers":{}}' >"$h/.cursor/mcp.json"
inst "$h" >/dev/null
check "edited mcp.json is not replaced" '{"mcpServers":{}}' "$(cat "$h/.cursor/mcp.json")"

# ---------- antigravity: a home that the app already uses ----------
h="$tmp/ag home"
mkdir -p "$h/.gemini/config" "$h/.gemini/antigravity"
echo '{"mine":{"Stop":[{"type":"command","command":"beep"}]}}' >"$h/.gemini/config/hooks.json"
echo '{"app":1}' >"$h/.gemini/config/config.json"
cp -Rp "$h" "$tmp/ag.orig"
before=$(snap "$h")
inst "$h" --dry-run >/dev/null
check "antigravity: dry-run changes nothing" "$before" "$(snap "$h")"
out=$(inst "$h")
check "antigravity: exit 0" 0 "$?"
check "antigravity: found, and Gemini CLI is not" antigravity "$(sed -n 's/^A.//p' "$h/.harness/state/manifest")"
check "antigravity: no Gemini CLI files" "antigravity config" "$(cd "$h/.gemini" && find . ! -name . -prune | sed 's|^\./||' | sort | paste -s -d ' ' -)"
check "antigravity: the user's group stays" beep "$(jq -r .mine.Stop[0].command "$h/.gemini/config/hooks.json")"
check "antigravity: config.json is untouched" '{"app":1}' "$(cat "$h/.gemini/config/config.json")"
check "antigravity: the user rules have a trigger" "trigger: always_on" "$(sed -n 2p "$h/.gemini/config/rules/jt-forge.md")"
check "antigravity: skill and subagent" "yes yes" "$(yes_no test -f "$h/.gemini/config/skills/verify/SKILL.md") $(yes_no test -f "$h/.gemini/config/agents/diff-reviewer.md")"
check "antigravity: names the permission list" yes "$(yes_no grep -qF "$root/adapters/antigravity/permissions.md" <<<"$out")"
check "antigravity: guard denies" deny "$(decision antigravity "$h")"
after=$(snap "$h")
inst "$h" >/dev/null
check "antigravity: re-run changes nothing" "$after" "$(snap "$h")"
mv "$h/.harness/hooks/run" "$h/.harness/hooks/run.gone"
check "antigravity: a missing hook still denies" deny "$(decision antigravity "$h" 2>/dev/null)"
mv "$h/.harness/hooks/run.gone" "$h/.harness/hooks/run"
inst "$h" --uninstall >/dev/null
check "antigravity: uninstall exit 0" 0 "$?"
check "antigravity: uninstall gives back hooks.json" yes "$(yes_no cmp -s "$tmp/ag.orig/.gemini/config/hooks.json" "$h/.gemini/config/hooks.json")"
check "antigravity: uninstall leaves only the user's 2 files" 2 "$(left "$h")"

# found <name> <folder or file below ~/.gemini>...: the agents that the installer finds.
found() {
  local home="$tmp/find-$1" p
  shift
  for p in "$@"; do case "$p" in *.json) echo '{}' >"$home/.gemini/$p" ;; *) mkdir -p "$home/.gemini/$p" ;; esac; done
  inst "$home" >/dev/null
  sed -n 's/^A.//p' "$home/.harness/state/manifest" | paste -s -d ' ' -
}
check "find: an empty ~/.gemini is Gemini CLI" gemini "$(found 1 .)"
check "find: settings.json is Gemini CLI" gemini "$(found 2 . settings.json)"
check "find: config is Antigravity" antigravity "$(found 3 config)"
check "find: antigravity is Antigravity" antigravity "$(found 4 antigravity)"
check "find: both" "antigravity gemini" "$(found 5 antigravity settings.json)"

# Uninstall of one of the two agents that share ~/.gemini
h="$tmp/share"
mkdir -p "$h"
inst "$h" --agent antigravity --agent gemini >/dev/null
inst "$h" --agent gemini --uninstall >/dev/null
check "shared folder: Antigravity stays" "deny no" "$(decision antigravity "$h") $(yes_no test -e "$h/.gemini/settings.json")"

# ---------- HARNESS_HOME, with a space ----------
h="$tmp/custom"
export HARNESS_HOME="$tmp/other place/harness"
mkdir -p "$h/.claude" "$h/.gemini" "$h/.cursor"
inst "$h" >/dev/null
check "HARNESS_HOME: exit 0" 0 "$?"
check "HARNESS_HOME: hooks are there" yes "$(yes_no test -x "$HARNESS_HOME/hooks/run")"
check "HARNESS_HOME: no ~/.harness" no "$(yes_no test -e "$h/.harness")"
inst "$h" --agent antigravity >/dev/null
for a in claude antigravity gemini grok; do check "HARNESS_HOME: $a wiring works" deny "$(decision "$a" "$h")"; done
inst "$h" --uninstall >/dev/null
check "HARNESS_HOME: uninstall leaves no files" "0 0" "$(left "$h") $(left "$HARNESS_HOME")"
unset HARNESS_HOME

# ---------- JSON with comments ----------
h="$tmp/comments"
mkdir -p "$h/.claude" "$h/.gemini"
printf '{\n  // my comment\n  "model": "opus"\n}\n' >"$h/.claude/settings.json"
cp "$h/.claude/settings.json" "$tmp/comments.orig"
out=$(inst "$h")
check "comments: exit 1" 1 "$?"
check "comments: file unchanged" yes "$(yes_no cmp -s "$tmp/comments.orig" "$h/.claude/settings.json")"
check "comments: says merge by hand" yes "$(yes_no grep -q 'PROBLEM  .claude/settings.json: not changed.*by hand' <<<"$out")"
check "comments: the text to merge is saved" yes "$(yes_no grep -q 'hooks/run claude' "$h/.harness/state/settings/claude.by-hand.json")"
check "comments: gemini is installed" deny "$(decision gemini "$h")"
check "comments: uninstall leaves the file alone" "0 yes" "$(rc inst "$h" --uninstall) $(yes_no cmp -s "$tmp/comments.orig" "$h/.claude/settings.json")"

inst "$h" >/dev/null
{ echo "// my comment"; cat "$h/.harness/state/settings/claude.by-hand.json"; } >"$h/.claude/settings.json"
check "merged by hand: uninstall exit 1" 1 "$(rc inst "$h" --uninstall)"
check "merged by hand: the hooks stay" yes "$(yes_no test -x "$h/.harness/hooks/run")"
rm "$h/.claude/settings.json"
check "cleaned by hand: uninstall exit 0, no files left" "0 0" "$(rc inst "$h" --uninstall) $(left "$h")"

# A settings file that breaks after the install: the hooks must stay, because the file still starts them.
h="$tmp/broken"
mkdir -p "$h/.claude"
inst "$h" >/dev/null
cp "$h/.claude/settings.json" "$tmp/good.json"
echo "// note" >>"$h/.claude/settings.json"
check "broken settings: uninstall exit 1" 1 "$(rc inst "$h" --uninstall)"
check "broken settings: the hooks stay" yes "$(yes_no test -x "$h/.harness/hooks/run")"
cat "$tmp/good.json" >"$h/.claude/settings.json"
check "repaired settings: uninstall exit 0" 0 "$(rc inst "$h" --uninstall)"
check "repaired settings: no files left" 0 "$(left "$h")"

# ---------- a newer version drops a file and a settings entry ----------
h="$tmp/newer"
mkdir -p "$h/.claude/rules"
inst "$h" >/dev/null
echo old >"$h/.claude/rules/gone.md"
printf 'F\t.claude/rules/gone.md\t%s\n' "$(cksum <"$h/.claude/rules/gone.md" | tr ' ' '-')" >>"$h/.harness/state/manifest"
for f in "$h/.claude/settings.json" "$h/.harness/state/settings/claude.ours.json"; do
  jq '.permissions.allow += ["Bash(dropped *)"]' "$f" >"$tmp/j" && cat "$tmp/j" >"$f"
done
inst "$h" >/dev/null
check "newer version: old file removed" no "$(yes_no test -e "$h/.claude/rules/gone.md")"
check "newer version: old file saved" 1 "$(find "$h/.harness/state/backup" -name gone.md | wc -l | tr -d ' ')"
check "newer version: old permission removed" 0 "$(grep -c 'dropped' "$h/.claude/settings.json")"

# ---------- a 0.5 install ----------
old_home() { # old_home <home>: hooks.json replaced a user file; the other files are from 0.5
  local c="$1/.cursor"
  mkdir -p "$c/hooks" "$c/bin" "$c/skills/verify" "$c/.jt-forge/backup/1"
  echo '{"mine":1}' >"$c/.jt-forge/backup/1/hooks.json"
  echo '{"old":1}' >"$c/hooks.json"
  echo old | tee "$c/hooks/guard-shell.sh" "$c/bin/trash" "$c/skills/verify/SKILL.md" >/dev/null
  echo "user hook" >"$c/hooks/my-own.sh"
  {
    printf 'F\thooks/guard-shell.sh\nF\tbin/trash\nF\tskills/verify/SKILL.md\n'
    printf 'B\thooks.json\t%s\nF\thooks.json\n' "$c/.jt-forge/backup/1/hooks.json"
  } >"$c/.jt-forge/manifest"
}
h="$tmp/old"
old_home "$h"
before=$(snap "$h")
inst "$h" --dry-run >/dev/null
check "0.5 install: dry-run changes nothing" "$before" "$(snap "$h")"
inst "$h" >/dev/null
check "0.5 install: exit 0" 0 "$?"
check "0.5 install: old hooks removed" "no no" "$(yes_no test -e "$h/.cursor/hooks/guard-shell.sh") $(yes_no test -e "$h/.cursor/bin")"
check "0.5 install: a copy is saved" 1 "$(find "$h/.harness/state/backup" -name guard-shell.sh | wc -l | tr -d ' ')"
check "0.5 install: user hook stays" "user hook" "$(cat "$h/.cursor/hooks/my-own.sh")"
check "0.5 install: skill is new" yes "$(yes_no cmp -s "$root/skills/verify/SKILL.md" "$h/.cursor/skills/verify/SKILL.md")"
check "0.5 install: old manifest deleted, old backup kept" "no yes" "$(yes_no test -e "$h/.cursor/.jt-forge/manifest") $(yes_no test -f "$h/.cursor/.jt-forge/backup/1/hooks.json")"
check "0.5 install: guard works" deny "$(decision grok "$h")"
inst "$h" --uninstall >/dev/null
check "0.5 install: uninstall restores the first hooks.json" '{"mine":1}' "$(cat "$h/.cursor/hooks.json")"
h="$tmp/old2"
old_home "$h"
inst "$h" --uninstall >/dev/null
check "0.5 install: 1.0 can uninstall it" '{"mine":1} no' "$(cat "$h/.cursor/hooks.json") $(yes_no test -e "$h/.cursor/skills")"

finish
