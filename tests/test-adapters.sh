#!/usr/bin/env bash
# Test the adapter data (wiring, mirrored policy, plugin manifests) and the staged file sets.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR disable=SC1091
. "$here/lib.sh"
export HARNESS_ROOT="$root"
# shellcheck source-path=SCRIPTDIR disable=SC1091
# shellcheck source=../scripts/lib/stage.sh
. "$root/scripts/lib/stage.sh"

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
ad="$root/adapters"
rc() { "$@" >/dev/null 2>&1; echo $?; }
yes_no() { if "$@"; then echo yes; else echo no; fi; }

# events: the event map of a wiring file. Antigravity has it in the group "jt-forge", the others in "hooks".
events='def events: .hooks // .["jt-forge"];'
# commands <wiring-file>: every hook command. Works for the nested and the flat format.
commands() { jq -r "$events"' events[][] | (.hooks[]? // .) | .command' "$1"; }

# ----- wiring: event, matcher, hook, timeout in seconds (SPEC 5.2) -----
edit='Edit|Write|MultiEdit|NotebookEdit'
cat >"$tmp/claude.want" <<EOF
PostToolUse $edit quality-on-edit 60
PreCompact - pre-compact-wip 120
PreToolUse Bash guard-shell 10
PreToolUse $edit tdd-guard 10
PreToolUse Read guard-read 10
SessionStart - session-start 10
Stop - stop-verify 600
UserPromptSubmit - remember-detect 5
EOF
cat >"$tmp/antigravity.want" <<'EOF'
PostToolUse write_file|edit_file quality-on-edit 60
PreInvocation - remember-detect 5
PreToolUse read_file guard-read 10
PreToolUse run_command|manage_task guard-shell 10
PreToolUse write_file|edit_file tdd-guard 10
SessionStart - session-start 10
Stop - stop-verify 600
EOF
cat >"$tmp/gemini.want" <<'EOF'
AfterAgent - stop-verify 600
AfterTool write_file|replace quality-on-edit 60
BeforeAgent - remember-detect 5
BeforeTool read_file|read_many_files guard-read 10
BeforeTool run_shell_command guard-shell 10
BeforeTool write_file|replace tdd-guard 10
PreCompress - pre-compact-wip 120
SessionStart - session-start 10
EOF
cat >"$tmp/grok.want" <<'EOF'
beforeReadFile - guard-read 10
beforeShellExecution - guard-shell 10
beforeSubmitPrompt - remember-detect 5
postToolUse Write quality-on-edit 60
preCompact - pre-compact-wip 120
preToolUse Write tdd-guard 10
sessionStart - session-start 10
stop - stop-verify 600
EOF
for a in claude antigravity gemini grok; do
  div=1
  [ "$a" != gemini ] || div=1000
  jq -r --argjson div "$div" --arg a "$a" "$events"'
    events | to_entries[] | .key as $event | .value[] | . as $group
    | (if has("hooks") then .hooks[] else . end)
    | (.command | capture("^\\{\\{HOOKS\\}\\}/run (?<agent>[a-z]+) (?<hook>[a-z-]+)( [|][|] printf .*)?$")) as $c
    | select($c.agent == $a)
    | ($group.matcher // "-" | if length > 60 then "(long)" else . end) as $m
    | "\($event) \($m) \($c.hook) \(.timeout / $div)"' "$ad/$a/hooks.json" | LC_ALL=C sort >"$tmp/$a.got"
  check "$a wiring: events, matchers, hooks, timeouts" "$(cat "$tmp/$a.want")" "$(cat "$tmp/$a.got")"
  check "$a wiring: every hook script exists" "0" \
    "$(commands "$ad/$a/hooks.json" | while read -r _ _ h _; do [ -f "$root/core/hooks/$h.sh" ] || echo miss; done | wc -l | tr -d ' ')"
done
check "claude wiring: only the guards block on failure" "guard-read guard-shell" \
  "$(jq -r '.hooks[][].hooks[] | select(.onFailure == "block") | .command | split(" ")[2]' "$ad/claude/hooks.json" | sort | paste -s -d ' ' -)"
check "grok wiring: only the guards fail closed" "guard-read guard-shell" \
  "$(jq -r '.hooks[][] | select(.failClosed) | .command | split(" ")[2]' "$ad/grok/hooks.json" | sort | paste -s -d ' ' -)"
guards=$(commands "$ad/antigravity/hooks.json" | grep -F ' || ')
check "antigravity wiring: only the guards have a deny for a missing file" "guard-shell guard-read" \
  "$(awk '{ print $3 }' <<<"$guards" | paste -s -d ' ' -)"
check "antigravity wiring: that deny is valid JSON" "deny deny" \
  "$(while IFS= read -r c; do sh -c "false ||${c#*||}" | jq -r .decision; done <<<"$guards" | paste -s -d ' ' -)"
check "antigravity wiring: tool events have groups, the others are flat lists" "PostToolUse PreToolUse" \
  "$(jq -r '.["jt-forge"] | to_entries[] | select(.value | all(has("hooks"))) | .key' "$ad/antigravity/hooks.json" | sort | paste -s -d ' ' -)"
check "gemini wiring: names match the hooks" "true" \
  "$(jq '[.hooks[][].hooks[] | .name == "harness-" + (.command | split(" ")[2])] | all' "$ad/gemini/hooks.json")"

# ----- mirrored policy (SPEC 6.1): the grok files are the source -----
for l in repo global; do
  # "npm:run lint*" is the command npm with the argument prefix "run lint".
  jq '[.terminalAllowlist[] | if contains(":") then sub(":"; " ") | rtrimstr("*") else . end]' \
    "$ad/grok/permissions.$l.json" >"$tmp/allow.json"
  check "$l allow list: claude mirrors grok" "$(jq -c 'map("Bash(" + . + " *)")' "$tmp/allow.json")" \
    "$(jq -c .permissions.allow "$ad/claude/settings.$l.json")"
  check "$l allow list: gemini mirrors grok" "$(jq -c 'map("run_shell_command(" + . + ")")' "$tmp/allow.json")" \
    "$(jq -c .tools.allowed "$ad/gemini/settings.$l.json")"
  check "$l claude: ask list" '["Bash(git push *)","Bash(gh pr create *)"]' "$(jq -c .permissions.ask "$ad/claude/settings.$l.json")"
  check "$l claude: no byline" '{"commit":"","pr":""}' "$(jq -c .attribution "$ad/claude/settings.$l.json")"
  check "$l gemini: loads AGENTS.md" '["AGENTS.md","GEMINI.md"]' "$(jq -c .context.fileName "$ad/gemini/settings.$l.json")"
done
check "network list: claude repo mirrors grok" "$(jq -c .networkPolicy.allow "$ad/grok/sandbox.repo.json")" \
  "$(jq -c .sandbox.network.allowedDomains "$ad/claude/settings.repo.json")"
check "network list: not in the claude machine settings" "false" "$(jq 'has("sandbox")' "$ad/claude/settings.global.json")"
check "claude deny list: repo and machine agree" "$(jq -c .permissions.deny "$ad/claude/settings.repo.json")" \
  "$(jq -c .permissions.deny "$ad/claude/settings.global.json")"

# antigravity: the user enters the rules by hand from permissions.md
rules_md="$ad/antigravity/permissions.md"
for l in allow:Allow ask:Ask; do
  check "antigravity rules: the ${l%:*} list mirrors claude" \
    "$(jq -r --arg l "${l%:*}" '.permissions[$l][] | ltrimstr("Bash(") | rtrimstr(" *)")' "$ad/claude/settings.repo.json")" \
    "$(awk -v h="### ${l#*:}" '/^#/ { on = ($0 == h) } on' "$rules_md" | sed -n 's/^command(\(.*\))$/\1/p')"
done
check "antigravity rules: the deny list has the exact names of claude" \
  "$(jq -r '.permissions.deny[] | ltrimstr("Read(") | rtrimstr(")") | select(contains("*") | not)' "$ad/claude/settings.repo.json" | sort)" \
  "$(sed -n 's/^read_file(\(.*\))$/\1/p' "$rules_md" | sort)"

# The secret-file list of the guard is one case pattern. Compare it without the .env names.
grep -h -F '*.pem |' "$root/core/hooks/lib/secret-names.sh" | sed 's/).*//' | tr '|' '\n' | tr -d ' ' | grep -v '^\.env' | sort -u >"$tmp/guard.txt"
jq -r '.permissions.deny[] | ltrimstr("Read(") | rtrimstr(")")' "$ad/claude/settings.repo.json" >"$tmp/deny.txt"
check "secret files: claude mirrors the guard" "$(cat "$tmp/guard.txt")" "$(grep -v '^\.env' "$tmp/deny.txt" | sort -u)"
check "secret files: claude .env names are exact" ".env .env.local .env.*.local .env.development .env.production" \
  "$(grep '^\.env' "$tmp/deny.txt" | paste -s -d ' ' -)"
check "secret files: .geminiignore mirrors .cursorignore" "$(grep -v '^#' "$ad/grok/cursorignore")" "$(grep -v '^#' "$ad/gemini/geminiignore")"

# ignored <file> <name>: succeed when the ignore file covers the name. The last match wins.
ignored() {
  local line rc=1
  while IFS= read -r line; do
    line="${line#"**/"}"
    # shellcheck disable=SC2053 # the right side is a pattern
    case "$line" in
      "" | "#"*) ;;
      "!"*) [[ "$2" == ${line#!} ]] && rc=1 ;;
      *) [[ "$2" == $line ]] && rc=0 ;;
    esac
  done <"$1"
  return "$rc"
}
grep -h -F '*.pem |' "$root/core/hooks/lib/secret-names.sh" | sed 's/).*//' | tr '|' '\n' | tr -d ' ' >"$tmp/names.txt"
check "secret files: the guard list was found" 15 "$(grep -c . "$tmp/names.txt")"
for f in gemini/geminiignore grok/cursorignore grok/global-ignore.txt; do
  missing=$(while read -r name; do ignored "$ad/$f" "${name/\*/x}" || echo "$name"; done <"$tmp/names.txt")
  check "secret files: $f covers every name of the guard" "" "$missing"
  check "secret files: $f does not cover other files" no "$(yes_no ignored "$ad/$f" main.ts)"
done
for f in gemini/geminiignore grok/cursorignore; do
  for name in .env.example .env.sample .env.template; do
    check "secret files: $f keeps $name" no "$(yes_no ignored "$ad/$f" "$name")"
  done
done

toml="$ad/gemini/policies/jt-forge.toml"
check "gemini policy: 3 deny rules, 1 ask rule" "3 1" \
  "$(grep -c '^decision = "deny"$' "$toml") $(grep -c '^decision = "ask_user"$' "$toml")"
check "gemini policy: each rule has one command key" "4 4" \
  "$(grep -cF '[[rule]]' "$toml") $(grep -cE '^command(Prefix|Regex) = ' "$toml")"
check "gemini policy: ask list" 'git push,gh pr create,git reset --hard,git clean,rm,printenv,' \
  "$(sed -n 's/^  "\(.*\)",$/\1/p' "$toml" | tr '\n' ',')"

# ----- JSON and plugin manifests (SPEC 9) -----
check "all JSON files parse" "0" \
  "$(find "$ad" "$root/.claude-plugin" -name '*.json' | while read -r f; do jq empty "$f" 2>/dev/null || echo "$f"; done | wc -l | tr -d ' ')"
plugin="$root/.claude-plugin/plugin.json"
market="$root/.claude-plugin/marketplace.json"
check "plugin: name" "jt-forge" "$(jq -r .name "$plugin")"
check "plugin: version equals VERSION" "$(tr -d '[:space:]' <"$root/VERSION")" "$(jq -r .version "$plugin")"
check "plugin: every path is relative and exists" "0" \
  "$(jq -r '.agents[], .hooks' "$plugin" | while read -r p; do [ "${p#./}" != "$p" ] && [ -f "$root/$p" ] || echo "$p"; done | wc -l | tr -d ' ')"
check "plugin: lists every subagent" "$(cd "$root/core/agents" && ls)" "$(jq -r '.agents[]' "$plugin" | sed 's|.*/||' | sort)"
# shellcheck disable=SC2016 # literal text
check "plugin: every hook command uses the plugin root" "8" \
  "$(commands "$root/$(jq -r .hooks "$plugin")" | grep -c '^"${CLAUDE_PLUGIN_ROOT}"/core/hooks/run claude ')"
check "marketplace: one plugin, this repo" "jt-forge ./" "$(jq -r '.plugins | select(length == 1) | .[0] | "\(.name) \(.source)"' "$market")"
check "manifests: no email address" "0" "$(cat "$plugin" "$market" | grep -c '@')"

# ----- staging: helpers -----
class_of() { awk -F'\t' -v p="$2" '$2 == p { print $1 ($3 == "" ? "" : ":" $3) }' "$1/manifest"; }
# commands_resolve <staged folder> <wiring file>: run each command from another folder in a shell,
# with a stub in place of "run", and count the commands that do not reach it.
# antigravity finds the repo with git: point git at the staged folder.
git init -q "$tmp/git"
commands_resolve() {
  local c
  commands "$2" | while IFS= read -r c; do
    c="${c%% || *}" # antigravity: without the deny for a missing file
    (cd "$1/tree" && GIT_DIR="$tmp/git/.git" GIT_WORK_TREE="$1/tree" CLAUDE_PROJECT_DIR="$1/tree" GEMINI_PROJECT_DIR="$1/tree" \
      sh -c "set -- $c; [ -x \"\$1\" ] && [ -f \"\${1%/run}/\$3.sh\" ]") || echo "$c"
  done | wc -l | tr -d ' '
}
common_checks() { # common_checks <label> <staged folder>
  check "$1: manifest lists exactly the files" "$(cd "$2/tree" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)" \
    "$(cut -f2 "$2/manifest" | LC_ALL=C sort)"
  check "$1: classes are known" "0" "$(cut -f1 "$2/manifest" | grep -cvxE 'managed|owned|json|block|keep|lock')"
  check "$1: no placeholder is left" "0" "$(grep -rlE '\{\{[A-Z_]+\}\}|@OWNER_GITHUB' "$2/tree" | wc -l | tr -d ' ')"
  check "$1: all JSON files parse" "0" \
    "$(find "$2/tree" -name '*.json' | while read -r f; do jq empty "$f" 2>/dev/null || echo "$f"; done | wc -l | tr -d ' ')"
  check "$1: no leftover file" "manifest tree" "$(cd "$2" && find . ! -name . -prune | sed 's|^\./||' | sort | paste -s -d ' ' -)"
}
# wiring_of <agent> [antigravity folder]
wiring_of() { case "$1" in claude) echo .claude/settings.json ;; antigravity) echo "${2:-.agents}/hooks.json" ;; gemini) echo .gemini/settings.json ;; grok) echo .cursor/hooks.json ;; esac; }
dir_of() { case "$1" in claude) echo .claude ;; antigravity) echo .agents ;; gemini) echo .gemini ;; grok) echo .cursor ;; esac; }

export OWNER_NAME="scratchowner" OWNER_EMAIL="1+scratchowner@users.noreply.github.com" OWNER_GITHUB="scratchowner"

# ----- repo layer: each agent alone -----
for a in claude antigravity gemini grok; do
  out="$tmp/repo-$a"
  check "repo $a: stage exit 0" "0" "$(STAGE_AGENTS="$a" STAGE_STACKS="" STAGE_SKILLS=0 rc stage_repo "$out")"
  common_checks "repo $a" "$out"
  for other in claude antigravity gemini grok; do
    want=no
    [ "$other" != "$a" ] || want=yes
    check "repo $a: has $(dir_of "$other")" "$want" "$(yes_no [ -d "$out/tree/$(dir_of "$other")" ])"
  done
  check "repo $a: every hook command resolves" "0" "$(commands_resolve "$out" "$out/tree/$(wiring_of "$a")")"
  want=8
  [ "$a" != antigravity ] || want=7 # no event before a compaction
  check "repo $a: $want hook commands" "$want" "$(commands "$out/tree/$(wiring_of "$a")" | wc -l | tr -d ' ')"
  check "repo $a: no skills" "no" "$(yes_no [ -d "$out/tree/$(dir_of "$a")/skills" ])"
  check "repo $a: no empty verify.d" "no" "$(yes_no [ -e "$out/tree/scripts/verify.d" ])"
  check "repo $a: rule sources are not copied" "no" "$(yes_no [ -e "$out/tree/rules" ])"
done

# ----- repo layer: all agents, both stacks, skills -----
out="$tmp/repo-all"
STAGE_AGENTS="grok gemini antigravity claude grok" STAGE_STACKS="expo-rn fastapi" STAGE_SKILLS=1 stage_repo "$out"
check "repo all: stage exit 0" "0" "$?"
common_checks "repo all" "$out"
while read -r want path; do
  check "repo all: $path" "$want" "$(class_of "$out" "$path")"
done <<'EOF'
owned AGENTS.md
managed .harness/hooks/run
managed .harness/hooks/guard-shell.sh
managed .harness/hooks/lib/common.sh
owned .harness/harness.env
owned .harness/owner.env
lock .harness/lock
managed scripts/verify
managed scripts/check-author.sh
managed scripts/file-length.sh
managed scripts/trash
managed scripts/usage-report
owned scripts/verify.d/10-expo-rn.sh
owned scripts/verify.d/22-fastapi-size.sh
owned scripts/ci-setup.d/20-fastapi.sh
owned apps/mobile/.dependency-cruiser.cjs
owned backend/.importlinter
owned .github/workflows/ci.yml
owned .github/CODEOWNERS
owned SECURITY.md
owned .gitleaks.toml
owned .pre-commit-config.yaml
owned commitlint.config.mjs
owned CLAUDE.md
json:claude .claude/settings.json
managed .claude/rules/00-core.md
owned .claude/rules/mobile.md
managed .claude/agents/diff-reviewer.md
managed .claude/skills/verify/SKILL.md
json:antigravity .agents/hooks.json
managed .agents/rules/00-core.md
owned .agents/rules/backend.md
managed .agents/agents/plan-reviewer.md
managed .agents/skills/verify/SKILL.md
managed GEMINI.md
json:gemini .gemini/settings.json
owned .geminiignore
managed .gemini/rules/security.md
owned .gemini/rules/backend.md
managed .gemini/agents/plan-reviewer.md
managed .gemini/skills/verify/SKILL.md
managed .cursor/hooks.json
owned .cursor/permissions.json
owned .cursor/sandbox.json
owned .cursor/environment.json
owned .cursorignore
managed .cursor/rules/00-core.mdc
owned .cursor/rules/mobile.mdc
managed .cursor/agents/diff-reviewer.md
managed .cursor/skills/verify/SKILL.md
EOF
for a in claude antigravity gemini grok; do
  check "repo all: every $a hook command resolves" "0" "$(commands_resolve "$out" "$out/tree/$(wiring_of "$a")")"
done
for f in scripts/verify scripts/check-author.sh scripts/file-length.sh scripts/trash scripts/usage-report .harness/hooks/run \
  .harness/hooks/guard-shell.sh .harness/hooks/stop-verify.sh; do
  check "repo all: $f is executable" "yes" "$(yes_no [ -x "$out/tree/$f" ])"
done
check "repo all: lock" "$(printf '%s\n' '# Written by jt-forge (scripts/apply.sh). Do not edit.' \
  "VERSION=$(cat "$root/VERSION")" 'AGENTS=claude antigravity gemini grok' 'STACKS=expo-rn fastapi' 'SKILLS=1')" "$(cat "$out/tree/.harness/lock")"
check "repo all: CLAUDE.md imports AGENTS.md" "@AGENTS.md" "$(cat "$out/tree/CLAUDE.md")"
check "repo all: every GEMINI.md import exists" "0" \
  "$(sed -n 's/^@//p' "$out/tree/GEMINI.md" | while read -r p; do [ -f "$out/tree/$p" ] || echo "$p"; done | wc -l | tr -d ' ')"
check "repo all: GEMINI.md names each rule" "$(find "$out/tree/.gemini/rules" -type f | wc -l | tr -d ' ')" \
  "$(grep -c '\.gemini/rules/' "$out/tree/GEMINI.md")"
check "repo all: grok rules are the sources" "same" \
  "$(cmp -s "$out/tree/.cursor/rules/mobile.mdc" "$root/stacks/expo-rn/rules/mobile.md" && echo same)"
check "repo all: stacks set the package managers" "PACKAGE_MANAGER_JS=npm PACKAGE_MANAGER_PY=uv" \
  "$(grep '^PACKAGE_MANAGER_' "$out/tree/.harness/harness.env" | paste -s -d ' ' -)"
check "repo all: other policy keys stay" "$(grep -c '' "$root/core/policy/harness.env")" "$(grep -c '' "$out/tree/.harness/harness.env")"
check "repo all: dependabot has 3 ecosystems" "3" "$(grep -c 'package-ecosystem' "$out/tree/.github/dependabot.yml")"
check "repo all: the stack sets the grok environment" "cd apps/mobile && npm ci" "$(jq -r .install "$out/tree/.cursor/environment.json")"
check "repo all: CODEOWNERS uses the owner" "1" "$(grep -c '^\*  *@scratchowner$' "$out/tree/.github/CODEOWNERS")"
check "repo all: owner.env" "$(printf 'OWNER_NAME="%s"\nOWNER_EMAIL="%s"\nOWNER_GITHUB="%s"' "$OWNER_NAME" "$OWNER_EMAIL" "$OWNER_GITHUB")" \
  "$(grep '^OWNER_' "$out/tree/.harness/owner.env")"

# ----- machine layer -----
out="$tmp/global"
STAGE_AGENTS="claude antigravity gemini grok" STAGE_HARNESS_HOME="$out/tree/.harness" stage_global "$out"
check "global: stage exit 0" "0" "$?"
common_checks "global" "$out"
while read -r want path; do
  check "global: $path" "$want" "$(class_of "$out" "$path")"
done <<'EOF'
managed .harness/hooks/run
managed .harness/bin/trash
managed .harness/bin/usage-report
json:claude .claude/settings.json
managed .claude/rules/jt-forge.md
managed .claude/skills/verify/SKILL.md
managed .claude/agents/diff-reviewer.md
json:antigravity .gemini/config/hooks.json
managed .gemini/config/rules/jt-forge.md
managed .gemini/config/skills/verify/SKILL.md
managed .gemini/config/agents/diff-reviewer.md
json:gemini .gemini/settings.json
managed .gemini/jt-forge-rules.md
block:jt-forge .gemini/GEMINI.md
managed .gemini/policies/jt-forge.toml
managed .gemini/skills/verify/SKILL.md
managed .gemini/agents/diff-reviewer.md
managed .cursor/hooks.json
managed .cursor/permissions.json
managed .cursor/sandbox.json
keep .cursor/mcp.json
managed .cursor/skills/verify/SKILL.md
managed .cursor/agents/diff-reviewer.md
EOF
for a in claude antigravity gemini grok; do
  check "global: every $a hook command resolves" "0" "$(commands_resolve "$out" "$out/tree/$(wiring_of "$a" .gemini/config)")"
done
for f in trash usage-report; do
  check "global: $f is executable" "yes" "$(yes_no [ -x "$out/tree/.harness/bin/$f" ])"
done
check "global: the GEMINI.md block imports the rules" "@./jt-forge-rules.md" "$(cat "$out/tree/.gemini/GEMINI.md")"

# ----- bad input -----
check "stage: unknown agent fails" "1" "$(STAGE_AGENTS="codex" rc stage_repo "$tmp/bad1")"
check "stage: no agent fails" "1" "$(STAGE_AGENTS="" rc stage_repo "$tmp/bad2")"
check "stage: unknown stack fails" "1" "$(STAGE_AGENTS="grok" STAGE_STACKS="rails" rc stage_repo "$tmp/bad3")"
check "stage: a used folder fails" "1" "$(STAGE_AGENTS="grok" rc stage_repo "$tmp/repo-grok")"
check "stage: global needs the harness home" "1" "$(STAGE_AGENTS="grok" STAGE_HARNESS_HOME="" rc stage_global "$tmp/bad4")"

finish
