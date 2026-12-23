# shellcheck shell=bash
# Build the full jt-forge file set in a staging folder. apply, install, and check all read it.
# Usage: set the input variables, source this file (it sources render.sh), call stage_repo or stage_global.
# Bash 3.2 compatible. Needs jq. On an error a function prints to stderr and returns 1.
#
# Input variables:
#   HARNESS_ROOT        the jt-forge folder
#   STAGE_AGENTS        space-separated: claude antigravity gemini grok (at least one)
#   STAGE_STACKS        space-separated folder names in stacks/. Order matters. May be empty. Repo layer only.
#   STAGE_SKILLS        1 to copy skills/ into the repo. Default 0. Repo layer only.
#   OWNER_NAME, OWNER_EMAIL, OWNER_GITHUB   commit identity. Repo layer only.
#   STAGE_HARNESS_HOME  absolute path of the harness home. Machine layer only.
#
# Output: <out>/tree/** (the files) and <out>/manifest. Manifest lines, sorted by path, one per file:
#   <class><TAB><path>[<TAB><extra>]
#   managed  the harness owns the file
#   owned    the user owns the file after the first install
#   json     settings to merge (merge.sh). extra: claude, antigravity, or gemini
#   block    text for a marked block (block_set). extra: the marker id, always jt-forge
#   keep     install only when missing
#   lock     .harness/lock, written on each apply
# SPEC: docs/SPEC.md 4 and 7.2

# shellcheck source=render.sh
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/render.sh"

stage_error() { echo "stage: $*" >&2; }

# stage_note <class> <path> [<extra>]: record a file. A later line for the same path wins.
stage_note() {
  if [ -n "${3:-}" ]; then
    printf '%s\t%s\t%s\n' "$1" "$2" "$3"
  else
    printf '%s\t%s\n' "$1" "$2"
  fi >>"$stage_out/manifest.raw"
}

# stage_file <class> <path> <src>: copy one file, with its mode, and record it.
stage_file() {
  [ -f "$3" ] || { stage_error "missing file: $3"; return 1; }
  mkdir -p "$(dirname "$stage_out/tree/$2")" || return 1
  cp -p "$3" "$stage_out/tree/$2" || return 1
  stage_note "$1" "$2"
}

# stage_dir <class> <path-prefix> <src-dir> [<skip>]
#   Copy each file below a folder. The prefix may be empty. <skip> is a top folder to leave out.
stage_dir() {
  local rel
  [ -d "$3" ] || { stage_error "missing folder: $3"; return 1; }
  while IFS= read -r rel; do
    if [ -n "${4:-}" ] && [ "${rel%%/*}" = "$4" ]; then continue; fi
    stage_file "$1" "${2:+$2/}$rel" "$3/$rel" || return 1
  done < <(cd "$3" && find . -type f ! -name .DS_Store | sed 's|^\./||' | LC_ALL=C sort)
}

# stage_text <class> <path> [<extra>]: write stdin to a file and record it.
stage_text() {
  mkdir -p "$(dirname "$stage_out/tree/$2")" || return 1
  cat >"$stage_out/tree/$2" || return 1
  stage_note "$1" "$2" "${3:-}"
}

# stage_run <class> <path> <extra> <command>...: write the output of a command. Fails when it fails.
stage_run() {
  local class="$1" path="$2" extra="$3" text
  shift 3
  text=$("$@") || { stage_error "cannot build $path"; return 1; }
  printf '%s\n' "$text" | stage_text "$class" "$path" "$extra"
}

# stage_begin <out>: check the shared input and start an empty staging folder.
stage_begin() {
  local a id known=" "
  stage_out="$1"
  if [ -z "${HARNESS_ROOT:-}" ] || [ ! -d "$HARNESS_ROOT/core" ]; then
    stage_error "HARNESS_ROOT is not the jt-forge folder"
    return 1
  fi
  [ ! -e "$stage_out/tree" ] || { stage_error "$stage_out/tree already exists"; return 1; }
  for a in ${STAGE_AGENTS:-}; do
    render_known_agent "$a" || return 1
    known="$known$a "
  done
  stage_agents=""
  for id in $KNOWN_AGENTS; do # sorted, no duplicates
    case "$known" in *" $id "*) stage_agents="${stage_agents:+$stage_agents }$id" ;; esac
  done
  [ -n "$stage_agents" ] || { stage_error "STAGE_AGENTS is empty"; return 1; }
  mkdir -p "$stage_out/tree" || return 1
  : >"$stage_out/manifest.raw"
}

# stage_end: write the sorted manifest.
stage_end() {
  awk -F'\t' '{ line[$2] = $0 } END { for (p in line) print line[p] }' "$stage_out/manifest.raw" |
    LC_ALL=C sort -t "$(printf '\t')" -k2,2 >"$stage_out/manifest" || return 1
  rm -f "${stage_out:?}/manifest.raw"
}

# stage_hooks: the hook scripts, in .harness/hooks.
stage_hooks() {
  local f
  stage_dir managed .harness/hooks "$HARNESS_ROOT/core/hooks" || return 1
  for f in "$stage_out"/tree/.harness/hooks/run "$stage_out"/tree/.harness/hooks/*.sh; do
    [ ! -f "$f" ] || chmod +x "$f" || return 1
  done
}

# stage_settings <agent> <settings-src> <hooks-dir-value>: print the native settings plus the hook wiring.
stage_settings() {
  local hooks
  hooks=$(render_hooks "$1" "$3") || return 1
  jq --argjson hooks "$hooks" '. + $hooks' "$2"
}

# stage_agent_common <agent> <folder> <skills 0|1>: the subagents and, when asked, the skills.
stage_agent_common() {
  local src
  for src in "$HARNESS_ROOT"/core/agents/*.md; do
    stage_run managed "$2/agents/$(basename "$src")" "" render_agent "$1" "$src" || return 1
  done
  [ "$3" != 1 ] || stage_dir managed "$2/skills" "$HARNESS_ROOT/skills"
}

# stage_config_dir <agent> [home]: print the config folder of an agent, in a repo or in the home folder.
stage_config_dir() {
  case "$1" in
    claude) echo .claude ;;
    antigravity) if [ "${2:-}" = home ]; then echo .gemini/config; else echo .agents; fi ;;
    gemini) echo .gemini ;;
    grok) echo .cursor ;;
  esac
}

# stage_policy_set <file.set>: apply KEY=VALUE lines to the staged harness.env.
stage_policy_set() {
  local line text env="$stage_out/tree/.harness/harness.env"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "" | "#"*) continue ;; esac
    text=$(key="${line%%=*}" value="${line#*=}" awk '
      index($0, ENVIRON["key"] "=") == 1 { print ENVIRON["key"] "=" ENVIRON["value"]; found = 1; next }
      { print }
      END { exit !found }' "$env") || {
      stage_error "$1 sets an unknown policy key: ${line%%=*}"
      return 1
    }
    printf '%s\n' "$text" >"$env" || return 1
  done <"$1"
}

# stage_stack <name>: the agent-neutral files of one stack.
stage_stack() {
  local dir="$HARNESS_ROOT/stacks/$1"
  [ ! -d "$dir/verify.d" ] || stage_dir owned scripts/verify.d "$dir/verify.d" || return 1
  [ ! -d "$dir/ci-setup.d" ] || stage_dir owned scripts/ci-setup.d "$dir/ci-setup.d" || return 1
  [ ! -d "$dir/files" ] || stage_dir owned "" "$dir/files" || return 1
  [ ! -f "$dir/harness.set" ] || stage_policy_set "$dir/harness.set" || return 1
  [ ! -f "$dir/dependabot.snippet.yml" ] ||
    cat "$dir/dependabot.snippet.yml" >>"$stage_out/tree/.github/dependabot.yml"
}

# stage_shared: the repo files that do not depend on the agent.
stage_shared() {
  local f s text owners="$stage_out/tree/.github/CODEOWNERS"
  # Rule sources are rendered for each agent (stage_repo_rules), not copied.
  stage_dir owned "" "$HARNESS_ROOT/template" rules || return 1
  for f in trash usage-report; do
    stage_file managed "scripts/$f" "$HARNESS_ROOT/core/bin/$f" || return 1
  done
  for f in verify check-author.sh file-length.sh trash usage-report; do
    stage_note managed "scripts/$f"
    chmod +x "$stage_out/tree/scripts/$f" || return 1
  done
  stage_hooks || return 1
  stage_file owned .harness/harness.env "$HARNESS_ROOT/core/policy/harness.env" || return 1
  for s in $stage_stacks; do stage_stack "$s" || return 1; done

  if [ -n "${OWNER_GITHUB:-}" ]; then
    text=$(sed "s|@OWNER_GITHUB|@$OWNER_GITHUB|g" "$owners") || return 1
    printf '%s\n' "$text" >"$owners" || return 1
  fi
  stage_text owned .harness/owner.env <<EOF || return 1
# Repo owner identity. Used by scripts/check-author.sh and the guard hook.
OWNER_NAME="${OWNER_NAME:-}"
OWNER_EMAIL="${OWNER_EMAIL:-}"
OWNER_GITHUB="${OWNER_GITHUB:-}"
EOF
  stage_text lock .harness/lock <<EOF
# Written by jt-forge (scripts/apply.sh). Do not edit.
VERSION=$(tr -d '[:space:]' <"$HARNESS_ROOT/VERSION")
AGENTS=$stage_agents
STACKS=$stage_stacks
SKILLS=$stage_skills
EOF
}

# stage_repo_rules <agent> <folder> <extension>: template rules are managed, stack rules are owned.
stage_repo_rules() {
  local src s
  for src in "$HARNESS_ROOT"/template/rules/*.md; do
    stage_run managed "$2/rules/$(basename "$src" .md).$3" "" render_rule "$1" "$src" || return 1
  done
  for s in $stage_stacks; do
    for src in "$HARNESS_ROOT/stacks/$s"/rules/*.md; do
      [ -f "$src" ] || continue
      stage_run owned "$2/rules/$(basename "$src" .md).$3" "" render_rule "$1" "$src" || return 1
    done
  done
}

# stage_repo_agent <agent>: the repo files of one agent.
stage_repo_agent() {
  local agent="$1" ad="$HARNESS_ROOT/adapters/$1" dir hooks s src
  dir=$(stage_config_dir "$agent")
  hooks=$(render_repo_hooks_dir "$agent") || return 1
  stage_agent_common "$agent" "$dir" "$stage_skills" || return 1
  case "$agent" in
    claude)
      stage_file owned CLAUDE.md "$ad/instructions.template.md" || return 1
      stage_run json .claude/settings.json claude \
        stage_settings claude "$ad/settings.repo.json" "$hooks" || return 1
      stage_repo_rules claude "$dir" md
      ;;
    antigravity)
      stage_run json .agents/hooks.json antigravity render_hooks antigravity "$hooks" || return 1
      stage_repo_rules antigravity "$dir" md
      ;;
    gemini)
      set -- "$HARNESS_ROOT"/template/rules/*.md
      for s in $stage_stacks; do
        for src in "$HARNESS_ROOT/stacks/$s"/rules/*.md; do
          [ ! -f "$src" ] || set -- "$@" "$src"
        done
      done
      stage_run managed GEMINI.md "" render_gemini_md "$@" || return 1
      stage_run json .gemini/settings.json gemini \
        stage_settings gemini "$ad/settings.repo.json" "$hooks" || return 1
      stage_file owned .geminiignore "$ad/geminiignore" || return 1
      stage_repo_rules gemini "$dir" md
      ;;
    grok)
      stage_run managed .cursor/hooks.json "" render_hooks grok "$hooks" || return 1
      stage_file owned .cursor/permissions.json "$ad/permissions.repo.json" || return 1
      stage_file owned .cursor/sandbox.json "$ad/sandbox.repo.json" || return 1
      stage_file owned .cursor/environment.json "$ad/environment.json" || return 1
      for s in $stage_stacks; do # a stack can replace the environment
        src="$HARNESS_ROOT/stacks/$s/grok/environment.json"
        [ ! -f "$src" ] || stage_file owned .cursor/environment.json "$src" || return 1
      done
      stage_file owned .cursorignore "$ad/cursorignore" || return 1
      stage_repo_rules grok "$dir" mdc
      ;;
  esac
}

# stage_repo <out>
#   Build the repo layer (SPEC 4.1). Paths are relative to the repo.
#   <out>/tree must not exist. Exit 0, or 1 on an error.
stage_repo() {
  local IFS=$' \t\n' stage_out stage_agents stage_stacks="" stage_skills a s
  stage_begin "$1" || return 1
  stage_skills="${STAGE_SKILLS:-0}"
  case "$stage_skills" in
    0 | 1) ;;
    *)
      stage_error "STAGE_SKILLS must be 0 or 1"
      return 1
      ;;
  esac
  for s in ${STAGE_STACKS:-}; do
    case "$s" in
      */* | .*)
        stage_error "bad stack name: $s"
        return 1
        ;;
    esac
    [ -d "$HARNESS_ROOT/stacks/$s" ] || { stage_error "unknown stack: $s"; return 1; }
    case " $stage_stacks " in
      *" $s "*) ;;
      *) stage_stacks="${stage_stacks:+$stage_stacks }$s" ;;
    esac
  done
  stage_shared || return 1
  for a in $stage_agents; do stage_repo_agent "$a" || return 1; done
  stage_end
}

# stage_global_agent <agent>: the machine files of one agent.
stage_global_agent() {
  local agent="$1" ad="$HARNESS_ROOT/adapters/$1" dir hooks
  dir=$(stage_config_dir "$agent" home)
  hooks=$(render_home_hooks_dir "$STAGE_HARNESS_HOME") || return 1
  stage_agent_common "$agent" "$dir" 1 || return 1
  case "$agent" in
    claude)
      stage_run json .claude/settings.json claude \
        stage_settings claude "$ad/settings.global.json" "$hooks" || return 1
      stage_file managed .claude/rules/jt-forge.md "$HARNESS_ROOT/core/rules/user-rules.md"
      ;;
    antigravity)
      stage_run json "$dir/hooks.json" antigravity render_hooks antigravity "$hooks" || return 1
      # user-rules.md has no frontmatter, so it becomes an always_on rule.
      stage_run managed "$dir/rules/jt-forge.md" "" render_rule antigravity "$HARNESS_ROOT/core/rules/user-rules.md"
      ;;
    gemini)
      stage_run json .gemini/settings.json gemini \
        stage_settings gemini "$ad/settings.global.json" "$hooks" || return 1
      stage_file managed .gemini/jt-forge-rules.md "$HARNESS_ROOT/core/rules/user-rules.md" || return 1
      echo '@./jt-forge-rules.md' | stage_text block .gemini/GEMINI.md jt-forge || return 1
      stage_file managed .gemini/policies/jt-forge.toml "$ad/policies/jt-forge.toml"
      ;;
    grok)
      stage_run managed .cursor/hooks.json "" render_hooks grok "$hooks" || return 1
      stage_file managed .cursor/permissions.json "$ad/permissions.global.json" || return 1
      stage_file managed .cursor/sandbox.json "$ad/sandbox.global.json" || return 1
      stage_file keep .cursor/mcp.json "$ad/mcp.json"
      ;;
  esac
}

# stage_global <out>
#   Build the machine layer (SPEC 4.2). Paths are relative to $HOME.
#   Exception: paths below .harness/ belong in STAGE_HARNESS_HOME, wherever that is.
#   The skills are always included. <out>/tree must not exist. Exit 0, or 1 on an error.
stage_global() {
  local IFS=$' \t\n' stage_out stage_agents a f
  [ -n "${STAGE_HARNESS_HOME:-}" ] || { stage_error "STAGE_HARNESS_HOME is not set"; return 1; }
  stage_begin "$1" || return 1
  stage_hooks || return 1
  for f in trash usage-report; do
    stage_file managed ".harness/bin/$f" "$HARNESS_ROOT/core/bin/$f" || return 1
    chmod +x "$stage_out/tree/.harness/bin/$f" || return 1
  done
  for a in $stage_agents; do stage_global_agent "$a" || return 1; done
  stage_end
}
