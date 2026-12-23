#!/usr/bin/env bash
# Test the build libraries: render.sh, merge.sh (settings and marked blocks), and build.sh --check.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/.." && pwd)
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR disable=SC1091
. "$here/lib.sh"
export HARNESS_ROOT="$root"
# shellcheck source-path=SCRIPTDIR disable=SC1091
# shellcheck source=../scripts/lib/render.sh
. "$root/scripts/lib/render.sh"
# shellcheck source-path=SCRIPTDIR disable=SC1091
# shellcheck source=../scripts/lib/merge.sh
. "$root/scripts/lib/merge.sh"

tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
rc() { "$@" >/dev/null 2>&1; echo $?; } # rc <command>...: print the exit code only
canon() { jq -S . "$1"; }               # canon <file>: JSON with sorted keys

# ----- render_rule -----
printf '%s\n' '---' 'alwaysApply: true' '---' '' '- Always.' >"$tmp/always.md"
printf '%s\n' '---' 'description: TS rules' 'globs: src/**/*.{ts,tsx}, lib/*.js' 'alwaysApply: false' '---' '' '- Typed.' >"$tmp/globs.md"
printf '%s\n' '---' 'description: "Use for auth"' 'alwaysApply: false' '---' '' '- Safe.' '' '---' 'end' >"$tmp/desc.md"

check "rule grok: source unchanged" "same" "$(render_rule grok "$tmp/globs.md" | cmp -s - "$tmp/globs.md" && echo same)"
check "rule claude: always-on is the body" "- Always." "$(render_rule claude "$tmp/always.md")"
# Variables here, because bash 3.2 expands {a,b} inside "$(...)".
want=$(printf '%s\n' '---' 'paths:' '  - "src/**/*.{ts,tsx}"' '  - "lib/*.js"' '---' '' '- Typed.')
got=$(render_rule claude "$tmp/globs.md")
check "rule claude: globs become paths" "$want" "$got"
check "rule claude: description becomes a scope line" \
  "$(printf '%s\n' '> Scope: Use for auth' '' '- Safe.' '' '---' 'end')" "$(render_rule claude "$tmp/desc.md")"
check "rule gemini: body only, a later --- stays" \
  "$(printf '%s\n' '- Safe.' '' '---' 'end')" "$(render_rule gemini "$tmp/desc.md")"
check "rule antigravity: always-on" "$(printf '%s\n' '---' 'trigger: always_on' '---' '' '- Always.')" \
  "$(render_rule antigravity "$tmp/always.md")"
want=$(printf '%s\n' '---' 'trigger: glob' 'globs: "src/**/*.ts, src/**/*.tsx, lib/*.js"' 'description: "TS rules"' '---' '' '- Typed.')
got=$(render_rule antigravity "$tmp/globs.md")
check "rule antigravity: globs, without a comma in braces" "$want" "$got"
check "rule antigravity: description" \
  "$(printf '%s\n' '---' 'trigger: model_decision' 'description: "Use for auth"' '---' '' '- Safe.' '' '---' 'end')" \
  "$(render_rule antigravity "$tmp/desc.md")"
printf '%s\n' '# No frontmatter' >"$tmp/plain.md"
check "rule antigravity: no frontmatter gives always_on" always_on \
  "$(render_rule antigravity "$tmp/plain.md" >"$tmp/r.md"; render_field "$tmp/r.md" trigger)"
printf '%s\n' '---' 'description: say "hi" \ bye' '---' 'x' >"$tmp/quote.md"
check "rule antigravity: YAML escapes" 'description: "say \"hi\" \\ bye"' "$(render_rule antigravity "$tmp/quote.md" | grep '^description')"
check "rule: unknown agent fails" "1" "$(rc render_rule codex "$tmp/desc.md")"
check "rule: missing file fails" "1" "$(rc render_rule claude "$tmp/none.md")"

# ----- render_gemini_md -----
render_gemini_md "$tmp/always.md" "$tmp/globs.md" "$tmp/desc.md" >"$tmp/GEMINI.md"
check "GEMINI.md: always-on rule is an import" "1" "$(grep -cxF '@./.gemini/rules/always.md' "$tmp/GEMINI.md")"
check "GEMINI.md: one import only" "1" "$(grep -c '^@' "$tmp/GEMINI.md")"
want="- \`.gemini/rules/globs.md\`: TS rules. Files: \`src/**/*.{ts,tsx}, lib/*.js\`"
got=$(grep -F 'rules/globs.md' "$tmp/GEMINI.md")
check "GEMINI.md: glob rule is a pointer" "$want" "$got"
check "GEMINI.md: description rule is a pointer" "1" "$(grep -cxF -- "- \`.gemini/rules/desc.md\`: Use for auth" "$tmp/GEMINI.md")"

# ----- render_agent -----
src="$root/core/agents/plan-reviewer.md"
for a in claude antigravity gemini grok; do
  render_agent "$a" "$src" >"$tmp/agent-$a.md"
  check "agent $a: name" "plan-reviewer" "$(render_field "$tmp/agent-$a.md" name)"
  check "agent $a: model" "inherit" "$(render_field "$tmp/agent-$a.md" model)"
  check "agent $a: body unchanged" "$(render_body "$src")" "$(render_body "$tmp/agent-$a.md")"
  check "agent $a: no comment in the frontmatter" "0" "$(awk 'NR > 1 && $0 == "---" { exit } /^#/' "$tmp/agent-$a.md" | wc -l | tr -d ' ')"
done
check "agent claude: tools" "Read, Grep, Glob, Bash" "$(render_field "$tmp/agent-claude.md" tools)"
check "agent grok: readonly" "true" "$(render_field "$tmp/agent-grok.md" readonly)"
check "agent gemini: tools list" "6" "$(grep -c '^  - ' "$tmp/agent-gemini.md")"
check "agent antigravity: tools, no edit tool" "read_file run_command send_message" \
  "$(sed -n 's/^  - //p' "$tmp/agent-antigravity.md" | paste -s -d ' ' -)"

# ----- render_hooks -----
# shellcheck disable=SC2016 # literal text
check "hooks: the value is JSON-escaped" '"$X Y"/hooks/run claude guard-shell' \
  "$(render_hooks claude '"$X Y"/hooks' | jq -r '.hooks.PreToolUse[0].hooks[0].command')"
check "hooks: empty folder fails" "1" "$(rc render_hooks claude "")"
check "home hooks: plain path" "/home/u/.harness/hooks" "$(render_home_hooks_dir /home/u/.harness)"
odd="$tmp/it's a home"
mkdir -p "$odd/hooks"
# shellcheck disable=SC2016 # literal text
printf '#!/bin/sh\necho "$1 $2"\n' >"$odd/hooks/run"
chmod +x "$odd/hooks/run"
check "home hooks: a path with a space and a quote runs" "grok stop-verify" \
  "$(sh -c "$(render_home_hooks_dir "$odd")/run grok stop-verify")"
check "home hooks: relative path fails" "1" "$(rc render_home_hooks_dir .harness)"
git init -q "$tmp/top"
mkdir -p "$tmp/top/.agents" "$tmp/top/.harness/hooks"
cp "$odd/hooks/run" "$tmp/top/.harness/hooks/run"
for d in .agents .; do
  check "repo hooks: antigravity finds the repo from $d" "antigravity stop-verify" \
    "$(cd "$tmp/top/$d" && sh -c "$(render_repo_hooks_dir antigravity)/run antigravity stop-verify")"
done

# ----- settings: merge, re-merge, unmerge -----
for a in claude gemini; do
  render_hooks "$a" /h/.harness/hooks | jq -s '.[0] + .[1]' "$root/adapters/$a/settings.global.json" - >"$tmp/$a.ours"
done
cat >"$tmp/claude.user" <<'EOF'
{
  "model": "opus",
  "attribution": {"commit": "mine"},
  "permissions": {"defaultMode": "plan", "allow": ["Bash(make *)", "Bash(git status *)"], "ask": []},
  "hooks": {
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "my-check"}]}],
    "Notification": [{"hooks": [{"type": "command", "command": "beep"}]}],
    "Stop": []
  }
}
EOF
cat >"$tmp/gemini.user" <<'EOF'
{
  "ui": {"theme": "Dracula"},
  "context": {"fileName": "NOTES.md"},
  "tools": {"sandbox": "docker"},
  "hooks": {"BeforeTool": [{"matcher": "run_shell_command", "hooks": [{"type": "command", "command": "my-check"}]}]}
}
EOF
for a in claude gemini; do
  user="$tmp/$a.user" ours="$tmp/$a.ours" merged="$tmp/$a.merged"
  case "$a" in claude) pre=PreToolUse ;; *) pre=BeforeTool ;; esac
  check "$a: user file alone is not current" "1" "$(rc settings_current "$a" "$user" "$ours")"
  check "$a: merge exit 0" "0" "$(rc merge_settings "$a" "$user" "$ours")"
  merge_settings "$a" "$user" "$ours" >"$merged"
  check "$a: user hook stays, and stays first" "my-check" "$(jq -r ".hooks.${pre}[0].hooks[0].command" "$merged")"
  check "$a: our 3 groups follow" "4" "$(jq ".hooks.$pre | length" "$merged")"
  merge_settings "$a" "$merged" "$ours" >"$tmp/$a.again"
  check "$a: re-merge gives the same bytes" "same" "$(cmp -s "$merged" "$tmp/$a.again" && echo same)"
  check "$a: merged file is current" "0" "$(rc settings_current "$a" "$merged" "$ours")"
  unmerge_settings "$a" "$merged" "$ours" "$user" >"$tmp/$a.back"
  check "$a: unmerge gives the user file back" "$(canon "$user")" "$(canon "$tmp/$a.back")"

  # An older harness entry is replaced, also in an event that is no longer used.
  jq --arg p "$pre" '.hooks[$p][1].hooks[0].command = "/old/hooks/run claude guard-shell"
    | .hooks.Gone = [{hooks: [{command: "/old/hooks/run grok gone"}]}]' "$merged" >"$tmp/$a.old"
  check "$a: old harness hooks are not current" "1" "$(rc settings_current "$a" "$tmp/$a.old" "$ours")"
  merge_settings "$a" "$tmp/$a.old" "$ours" >"$tmp/$a.new"
  check "$a: merge updates old harness hooks" "$(canon "$merged")" "$(canon "$tmp/$a.new")"

  # We created the file: nothing is left after the unmerge.
  merge_settings "$a" "$tmp/none" "$ours" >"$tmp/$a.created"
  check "$a: a new file has our content" "$(canon "$ours")" "$(canon "$tmp/$a.created")"
  check "$a: unmerge of a file we created gives {}" "{}" \
    "$(unmerge_settings "$a" "$tmp/$a.created" "$ours" "$tmp/none" | jq -c .)"

  # What the user changed after the install stays.
  jq --arg p "$pre" '.mine = {} | .hooks[$p][1].hooks += [{type: "command", command: "added-later"}]' \
    "$tmp/$a.created" >"$tmp/$a.edited"
  check "$a: later user edits survive the unmerge" \
    "{\"hooks\":{\"$pre\":[\"added-later\"]},\"mine\":{}}" \
    "$(unmerge_settings "$a" "$tmp/$a.edited" "$ours" "$tmp/none" | jq -cS '.hooks |= map_values(map(.hooks[].command))')"
  check "$a: a user hook in our group survives a merge" "1" \
    "$(merge_settings "$a" "$tmp/$a.edited" "$ours" | grep -c added-later)"
done
m="$tmp/claude.merged"
check "claude: user allow entries first, no duplicate" '["Bash(make *)","Bash(git status *)","Bash(git diff *)"]' "$(jq -c '.permissions.allow[:3]' "$m")"
check "claude: git status once" "1" "$(jq '[.permissions.allow[] | select(. == "Bash(git status *)")] | length' "$m")"
check "claude: user attribution wins, absent key added" '{"commit":"mine","pr":""}' "$(jq -c .attribution "$m")"
check "claude: other user keys stay" "opus plan beep" "$(jq -r '"\(.model) \(.permissions.defaultMode) \(.hooks.Notification[0].hooks[0].command)"' "$m")"
check "gemini: a fileName string becomes a list" '["NOTES.md","AGENTS.md","GEMINI.md"]' "$(jq -c .context.fileName "$tmp/gemini.merged")"
check "gemini: other user keys stay" "Dracula docker" "$(jq -r '"\(.ui.theme) \(.tools.sandbox)"' "$tmp/gemini.merged")"
echo '{"sandbox":{"enabled":false,"network":{"allowedDomains":["example.com"]}}}' >"$tmp/sandbox.user"
jq '.sandbox = input.sandbox' "$tmp/claude.ours" "$root/adapters/claude/settings.repo.json" >"$tmp/sandbox.ours"
merge_settings claude "$tmp/sandbox.user" "$tmp/sandbox.ours" >"$tmp/sandbox.merged"
check "claude: sandbox stays off when the user turned it off" "false" "$(jq .sandbox.enabled "$tmp/sandbox.merged")"
check "claude: domains are added after the user's" "example.com 6" "$(jq -r '.sandbox.network.allowedDomains | "\(.[0]) \(length)"' "$tmp/sandbox.merged")"
check "claude: sandbox unmerge" "$(canon "$tmp/sandbox.user")" \
  "$(unmerge_settings claude "$tmp/sandbox.merged" "$tmp/sandbox.ours" "$tmp/sandbox.user" | jq -S .)"

# antigravity: hooks.json maps hook names to events. The key jt-forge is ours.
render_hooks antigravity /h/.harness/hooks >"$tmp/ag.ours"
echo '{"mine":{"Stop":[{"command":"beep"}]},"other":{"enabled":false}}' >"$tmp/ag.user"
check "antigravity: user file alone is not current" 1 "$(rc settings_current antigravity "$tmp/ag.user" "$tmp/ag.ours")"
merge_settings antigravity "$tmp/ag.user" "$tmp/ag.ours" >"$tmp/ag.merged"
check "antigravity: other groups stay" "$(canon "$tmp/ag.user")" "$(jq -S 'del(.["jt-forge"])' "$tmp/ag.merged")"
check "antigravity: merged file is current" 0 "$(rc settings_current antigravity "$tmp/ag.merged" "$tmp/ag.ours")"
merge_settings antigravity "$tmp/ag.merged" "$tmp/ag.ours" >"$tmp/ag.again"
check "antigravity: re-merge gives the same bytes" same "$(cmp -s "$tmp/ag.merged" "$tmp/ag.again" && echo same)"
jq '.["jt-forge"].enabled = false' "$tmp/ag.merged" >"$tmp/ag.off"
check "antigravity: a disabled group is not current" 1 "$(rc settings_current antigravity "$tmp/ag.off" "$tmp/ag.ours")"
check "antigravity: merge repairs the group" "$(canon "$tmp/ag.merged")" "$(merge_settings antigravity "$tmp/ag.off" "$tmp/ag.ours" | jq -S .)"
check "antigravity: unmerge gives the user file back" "$(canon "$tmp/ag.user")" \
  "$(unmerge_settings antigravity "$tmp/ag.merged" "$tmp/ag.ours" "$tmp/ag.user" | jq -S .)"
echo '{"jt-forge":{"Stop":[]}}' >"$tmp/ag.same"
merge_settings antigravity "$tmp/ag.same" "$tmp/ag.ours" >"$tmp/ag.same2"
check "antigravity: unmerge restores a user group named jt-forge" '{"jt-forge":{"Stop":[]}}' \
  "$(unmerge_settings antigravity "$tmp/ag.same2" "$tmp/ag.ours" "$tmp/ag.same" | jq -c .)"
check "antigravity: unmerge of a file we created gives {}" "{}" \
  "$(unmerge_settings antigravity "$tmp/ag.ours" "$tmp/ag.ours" "$tmp/none" | jq -c .)"

printf '// comment\n{"a":1}\n' >"$tmp/jsonc"
echo '[]' >"$tmp/list"
echo '{"hooks":{"Stop":"x"}}' >"$tmp/badhooks"
: >"$tmp/empty"
check "merge: JSON with comments fails" "1" "$(rc merge_settings gemini "$tmp/jsonc" "$tmp/gemini.ours")"
check "merge: antigravity JSON with comments fails" "1" "$(rc merge_settings antigravity "$tmp/jsonc" "$tmp/ag.ours")"
check "merge: a top-level list fails" "1" "$(rc merge_settings gemini "$tmp/list" "$tmp/gemini.ours")"
check "merge: a broken hooks event fails" "1" "$(rc merge_settings claude "$tmp/badhooks" "$tmp/claude.ours")"
check "merge: an empty file counts as {}" "0" "$(rc merge_settings claude "$tmp/empty" "$tmp/claude.ours")"
check "merge: unknown kind fails" "1" "$(rc merge_settings grok "$tmp/none" "$tmp/claude.ours")"
check "merge: missing ours fails" "1" "$(rc merge_settings claude "$tmp/none" "$tmp/none")"

# ----- marked blocks -----
echo '@./jt-forge-rules.md' >"$tmp/text"
printf 'line 1\n\n' >"$tmp/doc"
cp "$tmp/doc" "$tmp/doc.before"
chmod 600 "$tmp/doc"
block_set "$tmp/doc" "$tmp/text"
check "block: added at the end" \
  "$(printf '%s\n' 'line 1' '' '' '<!-- jt-forge:start -->' '@./jt-forge-rules.md' '<!-- jt-forge:end -->')" "$(cat "$tmp/doc")"
check "block: file mode stays" "-rw-------" "$(find "$tmp/doc" -exec ls -l {} \; | cut -c1-10)"
cp "$tmp/doc" "$tmp/doc.once"
block_set "$tmp/doc" "$tmp/text"
check "block: set again changes nothing" "same" "$(cmp -s "$tmp/doc" "$tmp/doc.once" && echo same)"
echo 'after' >>"$tmp/doc"
echo 'new text' >"$tmp/text2"
block_set "$tmp/doc" "$tmp/text2"
check "block: replaced in place" "new text|<!-- jt-forge:end -->|after" "$(tail -n 3 "$tmp/doc" | paste -s -d '|' -)"
block_remove "$tmp/doc.once"
check "block: remove gives the old bytes back" "same" "$(cmp -s "$tmp/doc.once" "$tmp/doc.before" && echo same)"
check "block: remove without a block is fine" "0" "$(rc block_remove "$tmp/doc.before")"
block_set "$tmp/fresh" "$tmp/text"
block_remove "$tmp/fresh"
check "block: a file we created is empty after remove" "yes" "$([ -f "$tmp/fresh" ] && [ ! -s "$tmp/fresh" ] && echo yes)"
printf '%s\n' '<!-- jt-forge:start -->' 'user text' >"$tmp/broken"
cp "$tmp/broken" "$tmp/broken.before"
check "block: broken markers fail" "1" "$(rc block_set "$tmp/broken" "$tmp/text")"
check "block: a broken file is not changed" "same" "$(cmp -s "$tmp/broken" "$tmp/broken.before" && echo same)"

# ----- build.sh (on a copy, so that the test never changes the repo) -----
check "build --check: generated files are current" "0" "$(rc "$root/scripts/build.sh" --check)"
copy="$tmp/copy"
mkdir -p "$copy/scripts/lib"
cp -Rp "$root/adapters" "$root/core" "$copy/"
cp -p "$root/scripts/build.sh" "$copy/scripts/"
cp -p "$root/scripts/lib/render.sh" "$copy/scripts/lib/"
echo "stale" >>"$copy/adapters/claude/plugin/agents/diff-reviewer.md"
echo "extra" >"$copy/adapters/claude/plugin/agents/gone.md"
"$copy/scripts/build.sh" --check >"$tmp/build.log" 2>&1
check "build --check: stale files give exit 1" "1" "$?"
check "build --check: names the changed file" "1" "$(grep -c '^STALE .*agents/diff-reviewer.md$' "$tmp/build.log")"
check "build --check: names the file without a source" "1" "$(grep -c '^STALE .*agents/gone.md$' "$tmp/build.log")"
"$copy/scripts/build.sh" >/dev/null 2>&1
check "build: repairs the files" "0" "$(rc "$copy/scripts/build.sh" --check)"
check "build: unknown option exits 2" "2" "$(rc "$copy/scripts/build.sh" --nope)"

finish
