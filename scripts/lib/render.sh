# shellcheck shell=bash
# Render agent-neutral sources (rules, subagents, hook wiring) in the format of one agent.
# Usage: set HARNESS_ROOT to the jt-forge folder, then source this file. Bash 3.2 compatible.
# Every function prints to stdout. On an error it prints to stderr and returns 1.
# SPEC: docs/SPEC.md 7.1
# Docs: https://code.claude.com/docs/en/memory (path-scoped rules)
#       https://code.claude.com/docs/en/sub-agents
#       https://geminicli.com/docs/reference/configuration/
#       https://docs.grok.com/build/agents-window/hooks
#       https://antigravity.google/docs/rules , https://antigravity.google/docs/subagents

render_error() { echo "render: $*" >&2; }

# Every agent id, in the order of the lock and the manifest. Google replaced Gemini CLI
# with Antigravity, so gemini (legacy) is not in CURRENT_AGENTS, the default of apply.sh.
# Source: https://developers.googleblog.com/en/an-important-update-transitioning-gemini-cli-to-antigravity-cli/
KNOWN_AGENTS="claude antigravity gemini grok"
# shellcheck disable=SC2034 # read by apply.sh
CURRENT_AGENTS="claude antigravity grok"

# render_known_agent <agent>: succeed for an id in KNOWN_AGENTS. No output on success.
render_known_agent() {
  case "$1" in
    "" | *[!a-z]*) ;;
    *) case " $KNOWN_AGENTS " in *" $1 "*) return 0 ;; esac ;;
  esac
  render_error "unknown agent: $1"
  return 1
}

# render_field <src> <key>: print a frontmatter value without its quotes. Empty when absent.
render_field() {
  awk -v key="$2" '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, key ":") == 1 {
      v = substr($0, length(key) + 2)
      gsub(/^[ \t]+|[ \t]+$/, "", v)
      if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
      print v
      exit
    }' "$1"
}

# render_body <src>: print the text after the frontmatter, without leading blank lines.
render_body() {
  awk '
    NR == 1 && $0 == "---" { front = 1; next }
    front { if ($0 == "---") front = 0; next }
    !started && /^[ \t]*$/ { next }
    { started = 1; print }' "$1"
}

# render_globs <comma-list>: print one glob per line. A comma inside {braces} does not split.
render_globs() {
  printf '%s\n' "$1" | awk '
    function flush() { gsub(/^[ \t]+|[ \t]+$/, "", item); if (item != "") print item; item = "" }
    {
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        if (c == "{") depth++
        if (c == "}") depth--
        if (c == "," && depth == 0) flush(); else item = item c
      }
      flush()
    }'
}

# render_expand_braces: read globs, one per line. Print a line for each form of {a,b}.
# Antigravity splits its glob list at commas, so a comma inside braces would break a glob.
render_expand_braces() {
  awk '
    function expand(s,    i, j, n, parts, before, after) {
      if (!match(s, /[{][^{}]*[}]/)) { print s; return }
      before = substr(s, 1, RSTART - 1)
      after = substr(s, RSTART + RLENGTH)
      n = split(substr(s, RSTART + 1, RLENGTH - 2), parts, ",")
      for (i = 1; i <= n; i++) expand(before parts[i] after)
    }
    { expand($0) }'
}

# render_yaml_string <text>: print a double-quoted YAML string.
render_yaml_string() {
  printf '"%s"\n' "$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
}

# render_antigravity_rule <src>: a rule file without a valid trigger is silently discarded.
#   alwaysApply, or no scope at all: always_on. globs: glob. description: model_decision.
render_antigravity_rule() {
  local globs="" desc trigger=always_on
  desc=$(render_field "$1" description)
  if [ "$(render_field "$1" alwaysApply)" != "true" ]; then
    globs=$(render_globs "$(render_field "$1" globs)" | render_expand_braces |
      awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')
    if [ -n "$globs" ]; then trigger=glob; elif [ -n "$desc" ]; then trigger=model_decision; fi
  fi
  printf '%s\n' "---" "trigger: $trigger"
  [ -z "$globs" ] || printf 'globs: %s\n' "$(render_yaml_string "$globs")"
  [ -z "$desc" ] || printf 'description: %s\n' "$(render_yaml_string "$desc")"
  printf '%s\n' "---" ""
  render_body "$1"
}

# render_rule <agent> <src>
#   Input:  a Markdown rule with the frontmatter keys description, globs, alwaysApply.
#   Output: the rule file for the agent.
#     grok    the source, unchanged (install it as <name>.mdc)
#     claude  alwaysApply: body. globs: a paths list, then the body. description: a Scope line, then the body.
#     gemini  the body
#     antigravity  a trigger, the globs, and the description as frontmatter, then the body
render_rule() {
  local agent="$1" src="$2" globs desc
  render_known_agent "$agent" || return 1
  [ -f "$src" ] || { render_error "no such rule: $src"; return 1; }
  case "$agent" in
    grok)
      cat "$src"
      return
      ;;
    gemini)
      render_body "$src"
      return
      ;;
    antigravity)
      render_antigravity_rule "$src"
      return
      ;;
  esac
  if [ "$(render_field "$src" alwaysApply)" != "true" ]; then
    globs=$(render_field "$src" globs)
    desc=$(render_field "$src" description)
    if [ -n "$globs" ]; then
      printf '%s\n' "---" "paths:"
      render_globs "$globs" | sed 's/.*/  - "&"/'
      printf '%s\n' "---" ""
    elif [ -n "$desc" ]; then
      printf '> Scope: %s\n\n' "$desc"
    fi
  fi
  render_body "$src"
}

# render_gemini_md <rule-src>...
#   Input:  rule sources, in the order of the output.
#   Output: GEMINI.md. Always-on rules are imports. Each other rule is one pointer line.
#   Gemini CLI loads AGENTS.md itself (context.fileName), so this file does not import it.
render_gemini_md() {
  local src name globs text pointers=""
  for src in "$@"; do
    [ -f "$src" ] || { render_error "no such rule: $src"; return 1; }
  done
  cat <<'EOF'
# GEMINI.md

<!-- Generated by jt-forge. Do not edit. Put the instructions for this repo in AGENTS.md. -->

EOF
  for src in "$@"; do
    name=$(basename "$src" .md)
    if [ "$(render_field "$src" alwaysApply)" = "true" ]; then
      printf '@./.gemini/rules/%s.md\n' "$name"
      continue
    fi
    text=$(render_field "$src" description)
    globs=$(render_field "$src" globs)
    [ -z "$globs" ] || text="${text:+$text. }Files: \`$globs\`"
    pointers="$pointers- \`.gemini/rules/$name.md\`${text:+: $text}
"
  done
  [ -z "$pointers" ] || printf '\n%s\n\n%s' \
    "Read a rule file below before you work on a task or a file that it covers:" "$pointers"
}

# render_agent <agent> <src>
#   Input:  a subagent prompt with the frontmatter keys name and description.
#   Output: name, description, the lines of adapters/<agent>/agent.frontmatter (no comments), the body.
render_agent() {
  local agent="$1" src="$2" extra key
  render_known_agent "$agent" || return 1
  extra="$HARNESS_ROOT/adapters/$agent/agent.frontmatter"
  [ -f "$src" ] || { render_error "no such subagent: $src"; return 1; }
  [ -f "$extra" ] || { render_error "missing file: $extra"; return 1; }
  for key in name description; do
    [ -n "$(render_field "$src" "$key")" ] || { render_error "$src has no $key"; return 1; }
  done
  echo "---"
  for key in name description; do
    # Copy the source line, so that quotes stay as they are.
    awk -v key="$key" 'NR > 1 && $0 == "---" { exit } index($0, key ":") == 1 { print; exit }' "$src"
  done
  awk '!/^#/ && NF' "$extra"
  printf '%s\n' "---" ""
  render_body "$src"
}

# render_hooks <agent> <hooks-dir-value>
#   Input:  the hooks folder as the agent's shell must see it, raw (not JSON-escaped),
#           for example: "$CLAUDE_PROJECT_DIR"/.harness/hooks  (with the quotes).
#   Output: adapters/<agent>/hooks.json with {{HOOKS}} replaced. jq adds the JSON escapes.
render_hooks() {
  local agent="$1" value="$2" src
  render_known_agent "$agent" || return 1
  src="$HARNESS_ROOT/adapters/$agent/hooks.json"
  [ -n "$value" ] || { render_error "render_hooks needs a hooks folder"; return 1; }
  [ -f "$src" ] || { render_error "missing file: $src"; return 1; }
  jq --arg v "$value" \
    'walk(if type == "string" then split("{{HOOKS}}") | join($v) else . end)' "$src" || return 1
}

# render_repo_hooks_dir <agent>: print the {{HOOKS}} value for the repo layer (raw).
render_repo_hooks_dir() {
  render_known_agent "$1" || return 1
  # shellcheck disable=SC2016 # the agent's shell expands these variables, not this one
  case "$1" in
    claude) printf '%s\n' '"$CLAUDE_PROJECT_DIR"/.harness/hooks' ;;
    # Antigravity sets no project variable. A hook starts in the folder of its hooks.json (.agents/).
    # Source: https://antigravity.google/docs/ide/extensions/acp
    antigravity) printf '%s\n' '"$(git rev-parse --show-toplevel)"/.harness/hooks' ;;
    gemini) printf '%s\n' '"$GEMINI_PROJECT_DIR"/.harness/hooks' ;;
    grok) printf '%s\n' '.harness/hooks' ;;
  esac
}

# render_home_hooks_dir <harness-home>: print the {{HOOKS}} value for the machine layer (raw).
#   The path is shell-quoted only when it has a special character, for example a space.
render_home_hooks_dir() {
  case "$1" in
    /*) ;;
    *)
      render_error "the harness home must be an absolute path: '$1'"
      return 1
      ;;
  esac
  case "$1" in
    *[!A-Za-z0-9_./-]*) printf "'%s'/hooks\n" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")" ;;
    *) printf '%s/hooks\n' "$1" ;;
  esac
}
