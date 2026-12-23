#!/usr/bin/env bash
# Install the machine layer: the hooks in ~/.harness, and the config of each agent in your home folder.
#
# Usage: scripts/install-global.sh [--agent NAME]... [--dry-run] [--uninstall]
#   --agent      claude, antigravity, gemini (legacy), grok, or all. Can repeat.
#                Default: each agent that it finds. With --uninstall: each installed agent.
#   --dry-run    show what would happen. Change nothing.
#   --uninstall  remove what this script added. Restore the files it replaced. Your own settings stay.
# Exit: 0 done, 1 a problem (for example a settings file to merge by hand), 2 wrong usage.
#
# HARNESS_HOME changes the folder of the hooks (default ~/.harness).
# Safe to run again. Before it changes a file, it saves a copy in $HARNESS_HOME/state/backup/<time>/.
# Settings of Claude Code, Antigravity, and Gemini CLI are merged. Grok Build files are replaced, but never mcp.json.
set -euo pipefail

HARNESS_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/stage.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/stage.sh"
# shellcheck source=lib/merge.sh
# shellcheck source-path=SCRIPTDIR
. "$HARNESS_ROOT/scripts/lib/merge.sh"

agents=""
dry=0
mode=install

usage_error() { echo "$* Use --help." >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --agent)
      case "${2:-}" in
        all) agents="$KNOWN_AGENTS" ;;
        *)
          render_known_agent "${2:-}" 2>/dev/null || usage_error "Unknown agent: ${2:-none}."
          agents="$agents $2"
          ;;
      esac
      shift
      ;;
    --dry-run) dry=1 ;;
    --uninstall) mode=uninstall ;;
    -h | --help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    *) usage_error "Unknown option: $1." ;;
  esac
  shift
done

[ -n "${HOME:-}" ] && [ -d "$HOME" ] || { echo "HOME is not a folder." >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is not installed. Install it first: the hooks need it too." >&2; exit 1; }
hh="${HARNESS_HOME:-$HOME/.harness}"
hh="${hh%/}"
case "$hh" in /?*) ;; *) usage_error "HARNESS_HOME must be an absolute path." ;; esac

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
state="$hh/state"
legacy="$HOME/.cursor/.jt-forge/manifest" # version 0.5
tag=""
[ "$dry" -eq 0 ] || tag="[dry-run] "
say() { printf '%s\n' "$*"; }
act() { say "$tag$*"; }
problems=0
problem() { act "PROBLEM  $1"; problems=$((problems + 1)); }

# Backup folder. A second run in the same second gets its own folder.
stamp="$state/backup/$(date +%Y%m%d-%H%M%S)"
backup="$stamp"
n=1
while [ -e "$backup" ]; do backup="$stamp-$n"; n=$((n + 1)); done

# ---- Paths: the manifest uses paths relative to $HOME. .harness/ means $HARNESS_HOME. ----
dest() { case "$1" in .harness/*) printf '%s' "$hh/${1#.harness/}" ;; *) printf '%s' "$HOME/$1" ;; esac; }
# ~/.gemini/config belongs to Antigravity. The rest of ~/.gemini belongs to Gemini CLI.
agent_of() { case "$1" in .claude/*) echo claude ;; .gemini/config/*) echo antigravity ;; .gemini/*) echo gemini ;; .cursor/*) echo grok ;; *) echo shared ;; esac; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }

# ---- Manifest of what is installed. One line per record: <kind><TAB><path>[<TAB><extra>] ----
#   A <agent>            an installed agent
#   F <path> <checksum>  a file that we wrote. No checksum: taken over from version 0.5.
#   B <path> <backup>    the user's file that we replaced
#   J <path> <kind>      settings that we merged. Copies: state/settings/<kind>.{ours,before}.json
#   K <path> [new]       a marked block that we added. new: we created the file.
# The script works on a copy, so a dry run can use the same code.
man="$work/manifest.now"
: >"$man"
[ ! -f "$state/manifest" ] || cat "$state/manifest" >"$man"
make_state() {
  mkdir -p "$state/settings"
  chmod 700 "$state" # the copies can hold tokens from your settings
}
man_save() {
  [ "$dry" -eq 0 ] || return 0
  if [ -s "$man" ]; then
    make_state
    cat "$man" >"$state/manifest"
  else
    rm -f "$state/manifest"
  fi
}
man_get() { awk -F'\t' -v k="$1" -v p="$2" '$1 == k && $2 == p { print $3 }' "$man"; }
man_has() { awk -F'\t' -v k="$1" -v p="$2" '$1 == k && $2 == p { f = 1 } END { exit !f }' "$man"; }
man_drop() { awk -F'\t' -v k="$1" -v p="$2" '!($1 == k && $2 == p)' "$man" >"$man.new"; }
man_del() { # man_del <kind> <path>
  man_drop "$1" "$2"
  mv "$man.new" "$man"
  man_save
}
man_set() { # man_set <kind> <path> [<extra>]
  man_drop "$1" "$2"
  if [ -n "${3:-}" ]; then printf '%s\t%s\t%s\n' "$1" "$2" "$3"; else printf '%s\t%s\n' "$1" "$2"; fi >>"$man.new"
  mv "$man.new" "$man"
  man_save
}
checksum() { cksum <"$1" | tr ' ' '-'; }

save_copy() { # save_copy <path>: back up the current file.
  [ "$dry" -eq 0 ] && [ -f "$(dest "$1")" ] || return 0
  make_state
  mkdir -p "$(dirname "$backup/$1")"
  cp -p "$(dest "$1")" "$backup/$1"
}
put() { # put <src> <path>: copy a file with its mode.
  [ "$dry" -eq 0 ] || return 0
  mkdir -p "$(dirname "$(dest "$2")")"
  cp -p "$1" "$(dest "$2")"
}
write() { # write <src> <path>: change the content only. Keeps the file mode and a symlink.
  [ "$dry" -eq 0 ] || return 0
  mkdir -p "$(dirname "$(dest "$2")")"
  cat "$1" >"$(dest "$2")"
}
same_json() { jq -e -n --slurpfile a "$1" --slurpfile b "$2" '$a == $b' >/dev/null 2>&1; }

# ---- Install ----
install_file() { # install_file <managed|keep> <path> <src>
  local d
  d=$(dest "$2")
  if ! exists "$d"; then
    act "install  $2"
    put "$3" "$2"
    man_set F "$2" "$(checksum "$3")"
  elif [ ! -f "$d" ]; then
    problem "$2: not a regular file. Not changed."
  elif cmp -s "$3" "$d" && { [ ! -x "$3" ] || [ -x "$d" ]; }; then
    say "same     $2"
    # An equal file that is not in the manifest is the user's. But the hooks and their wiring are ours.
    case "$2" in .harness/* | .cursor/hooks.json) man_has F "$2" || man_set F "$2" "$(checksum "$3")" ;; esac
    ! man_has F "$2" || [ -n "$(man_get F "$2")" ] || man_set F "$2" "$(checksum "$3")"
  elif [ "$1" = keep ]; then
    act "skip     $2 (file exists). Merge by hand from: $HARNESS_ROOT/adapters/grok/$(basename "$2")"
  else
    act "update   $2 (old copy: $backup/$2)"
    save_copy "$2"
    man_has F "$2" || man_has B "$2" || man_set B "$2" "$backup/$2"
    put "$3" "$2"
    man_set F "$2" "$(checksum "$3")"
  fi
}

install_json() { # install_json <path> <kind> <ours>
  local d base ours="$state/settings/$2.ours.json" before="$state/settings/$2.before.json"
  local by_hand="$state/settings/$2.by-hand.json"
  d=$(dest "$1")
  base="$d"
  # A newer version: take the old entries out first, so an entry that we dropped does not stay.
  if man_has J "$1" && [ -f "$ours" ] && ! same_json "$ours" "$3"; then
    base="$work/base.json"
    unmerge_settings "$2" "$d" "$ours" "$before" >"$base" 2>/dev/null || base="$d"
  fi
  if ! merge_settings "$2" "$base" "$3" >"$work/merged.json"; then
    problem "$1: not changed. The hooks do not run until you merge it by hand from: $by_hand"
    if [ "$dry" -eq 0 ]; then
      make_state
      cat "$3" >"$by_hand"
    fi
    return 0
  fi
  if [ "$dry" -eq 0 ]; then
    make_state
    rm -f "$by_hand"
    if ! man_has J "$1"; then
      rm -f "$before"
      [ ! -s "$d" ] || cat "$d" >"$before"
    fi
    cat "$3" >"$ours"
  fi
  man_has J "$1" || man_set J "$1" "$2" # before the write, so an interrupted run can be undone
  if [ -s "$d" ] && same_json "$d" "$work/merged.json"; then
    say "same     $1"
    return 0
  elif exists "$d"; then
    act "merge    $1 (old copy: $backup/$1)"
    save_copy "$1"
  else
    act "install  $1"
  fi
  write "$work/merged.json" "$1"
}

install_block() { # install_block <path> <text>
  local d new=""
  d=$(dest "$1")
  : >"$work/block"
  if [ -f "$d" ]; then cat "$d" >"$work/block"; else new=new; fi
  if ! block_set "$work/block" "$2"; then
    problem "$1: not changed."
  elif [ -f "$d" ] && cmp -s "$work/block" "$d"; then
    say "same     $1"
  else
    act "block    $1"
    save_copy "$1"
    man_has K "$1" || man_set K "$1" "$new"
    write "$work/block" "$1"
  fi
}

# ---- Remove ----
remove_empty_dirs() { # remove_empty_dirs <folder>: go up. Stop at the agent folder or $HARNESS_HOME.
  local dir="$1"
  while :; do
    case "$dir" in "$HOME" | "$hh" | "$HOME/.claude" | "$HOME/.gemini" | "$HOME/.gemini/config" | "$HOME/.cursor" | / | . | "") return 0 ;; esac
    rmdir "$dir" 2>/dev/null || return 0
    dir=$(dirname "$dir")
  done
}

remove_file() { # remove_file <path>
  local d bak
  d=$(dest "$1")
  bak=$(man_get B "$1")
  if [ -f "$d" ] && [ "$(checksum "$d")" != "$(man_get F "$1")" ]; then
    act "save     $1 (not the installed version. Copy: $backup/$1)"
    save_copy "$1"
  fi
  if [ -n "$bak" ] && [ -f "$bak" ]; then
    act "restore  $1 (from $bak)"
    put "$bak" "$1"
  elif exists "$d"; then
    act "remove   $1"
    if [ "$dry" -eq 0 ]; then
      rm -f "$d"
      remove_empty_dirs "$(dirname "$d")"
    fi
  else
    act "gone     $1"
  fi
  man_del B "$1"
  man_del F "$1"
}

remove_old() { # remove_old <path>: a file that only an older version had. Keep a copy.
  local d
  d=$(dest "$1")
  act "remove   $1 (not in this version. Copy: $backup/$1)"
  if [ "$dry" -eq 0 ] && [ -f "$d" ]; then
    save_copy "$1"
    rm -f "$d"
    remove_empty_dirs "$(dirname "$d")"
  fi
  man_del B "$1"
  man_del F "$1"
}

remove_json() { # remove_json <path> <kind>. Returns 1 when the file still has our hooks.
  local d ours="$state/settings/$2.ours.json" before="$state/settings/$2.before.json"
  d=$(dest "$1")
  if ! exists "$d"; then
    act "gone     $1"
  elif ! unmerge_settings "$2" "$d" "$ours" "$before" >"$work/rest.json"; then
    problem "$1: not changed. Remove the hooks that contain 'hooks/run $2' by hand, then run this again."
    return 1
  elif [ ! -f "$before" ] && [ "$(jq -c . "$work/rest.json")" = "{}" ]; then
    act "remove   $1"
    save_copy "$1"
    [ "$dry" -eq 1 ] || rm -f "$d"
  else
    act "unmerge  $1 (old copy: $backup/$1)"
    save_copy "$1"
    # Nothing else changed: give the user's file back byte for byte.
    if [ -f "$before" ] && same_json "$before" "$work/rest.json"; then cat "$before" >"$work/rest.json"; fi
    write "$work/rest.json" "$1"
  fi
  [ "$dry" -eq 1 ] || rm -f "$ours" "$before"
  man_del J "$1"
}

remove_block() { # remove_block <path>
  local d
  d=$(dest "$1")
  if ! exists "$d"; then
    act "gone     $1"
  else
    cat "$d" >"$work/block"
    if ! block_remove "$work/block"; then
      problem "$1: not changed. Remove the jt-forge block by hand, then run this again."
      return 0
    fi
    act "unblock  $1"
    save_copy "$1"
    if [ "$(man_get K "$1")" = new ] && [ ! -s "$work/block" ]; then
      [ "$dry" -eq 1 ] || rm -f "$d"
    else
      write "$work/block" "$1"
    fi
  fi
  man_del K "$1"
}

# ---- Version 0.5 kept its files and its manifest in ~/.cursor. Take the records over. ----
take_over_legacy() {
  local kind rel extra
  [ -f "$legacy" ] || return 0
  say "Found a 0.5 install in ~/.cursor. Its backups stay in ~/.cursor/.jt-forge/backup."
  while IFS=$'\t' read -r kind rel extra; do
    case "$kind" in
      F) man_has F ".cursor/$rel" || man_set F ".cursor/$rel" ;;
      B) man_has B ".cursor/$rel" || man_set B ".cursor/$rel" "$extra" ;;
    esac
  done <"$legacy"
  [ "$dry" -eq 1 ] || rm -f "$legacy"
}

# settings_of <agent>: the settings file that we merge. Empty for an agent without one.
settings_of() {
  case "$1" in claude | gemini) echo ".$1/settings.json" ;; antigravity) echo .gemini/config/hooks.json ;; esac
}

# find_agents: print each agent that has a config folder in $HOME.
# Antigravity and Gemini CLI share ~/.gemini. Antigravity has its own folders there. Gemini CLI has
# settings.json. A ~/.gemini folder with neither counts as Gemini CLI.
# Folders: https://antigravity.google/docs/hooks , https://antigravity.google/docs/customization-discovery
find_agents() {
  local d antigravity=""
  for d in config antigravity antigravity-cli antigravity-ide; do
    [ ! -d "$HOME/.gemini/$d" ] || antigravity=1
  done
  [ ! -d "$HOME/.claude" ] || echo claude
  [ -z "$antigravity" ] || echo antigravity
  if [ -f "$HOME/.gemini/settings.json" ] || { [ -d "$HOME/.gemini" ] && [ -z "$antigravity" ]; }; then echo gemini; fi
  [ ! -d "$HOME/.cursor" ] || echo grok
}

install_all() {
  local a class rel extra tab
  tab=$(printf '\t')
  [ -n "$agents" ] || agents=$(find_agents | paste -s -d ' ' -)
  if [ -z "$agents" ]; then
    echo "No agent found (~/.claude, ~/.gemini, ~/.cursor). Pick one with --agent." >&2
    exit 1
  fi
  # shellcheck disable=SC2034 # read by stage_global
  STAGE_AGENTS="$agents" STAGE_HARNESS_HOME="$hh"
  stage_global "$work/stage" || exit 1

  case " $agents " in *" grok "*) take_over_legacy ;; esac
  for a in $agents; do man_has A "$a" || man_set A "$a"; done

  # The hooks first: a settings file must never name a hook that is not there.
  grep "^[a-z]*$tab\.harness/" "$work/stage/manifest" >"$work/order"
  grep -v "^[a-z]*$tab\.harness/" "$work/stage/manifest" >>"$work/order"
  while IFS=$'\t' read -r class rel extra; do
    case "$class" in
      json) install_json "$rel" "$extra" "$work/stage/tree/$rel" ;;
      block) install_block "$rel" "$work/stage/tree/$rel" ;;
      *) install_file "$class" "$rel" "$work/stage/tree/$rel" ;;
    esac
  done <"$work/order"

  # Files of an older version that this version does not have.
  cut -f2 "$work/stage/manifest" >"$work/paths"
  cat "$man" >"$work/installed"
  while IFS=$'\t' read -r class rel extra; do
    [ "$class" = F ] || continue
    case " $agents shared " in *" $(agent_of "$rel") "*) ;; *) continue ;; esac
    grep -qxF "$rel" "$work/paths" || remove_old "$rel"
  done <"$work/installed"

  case " $agents " in
    *" antigravity "*)
      say ""
      say "Next steps for Antigravity (by hand: it has no documented settings file for this):"
      say "  1. Open Settings > Permissions and add the rules from: $HARNESS_ROOT/adapters/antigravity/permissions.md"
      say "  2. Check that the app finds jq. Without jq, the guards block each command. See docs/agents/antigravity.md"
      ;;
  esac
  case " $agents " in
    *" grok "*)
      say ""
      say "Next steps for Grok Build (by hand: it has no file for these settings):"
      say "  1. Paste this text into the user rules: $HARNESS_ROOT/core/rules/user-rules.md"
      say "  2. Paste these patterns into the global ignore list: $HARNESS_ROOT/adapters/grok/global-ignore.txt"
      say "  3. Set the GITHUB_MCP_TOKEN environment variable (read-only token) before you use the github MCP server."
      ;;
  esac
}

uninstall_all() {
  local a kind rel extra dirty_json=0 left=0
  case " ${agents:-grok} " in *" grok "*) take_over_legacy ;; esac
  if [ ! -s "$man" ]; then
    say "Nothing to uninstall: no manifest at $state/manifest"
    return 0
  fi
  [ -n "$agents" ] || agents="$KNOWN_AGENTS"
  cat "$man" >"$work/installed"
  # Settings and wiring first, the hooks last: a settings file must never name a hook that is gone.
  while IFS=$'\t' read -r kind rel extra; do
    case " $agents " in *" $(agent_of "$rel") "*) ;; *) continue ;; esac
    case "$kind" in
      F) remove_file "$rel" ;;
      J) remove_json "$rel" "$extra" || dirty_json=1 ;;
      K) remove_block "$rel" ;;
    esac
  done <"$work/installed"
  for a in $agents; do
    rel=$(settings_of "$a")
    if [ -n "$rel" ] && ! man_has J "$rel" && grep -q "hooks/run $a " "$HOME/$rel" 2>/dev/null; then
      problem "$rel: you merged the hooks by hand. Remove the hooks that contain 'hooks/run $a', then run this again."
      dirty_json=1
      continue
    fi
    [ "$dry" -eq 1 ] || rm -f "$state/settings/$a.by-hand.json"
    # Keep the record of an agent whose settings we could not clean.
    awk -F'\t' '$1 == "J" || $1 == "K" { print $2 }' "$man" >"$work/kept"
    while IFS= read -r rel; do
      [ "$(agent_of "$rel")" != "$a" ] || continue 2
    done <"$work/kept"
    man_del A "$a"
  done
  for a in $KNOWN_AGENTS; do ! man_has A "$a" || left=1; done

  if [ "$dirty_json" -eq 1 ]; then
    say "The hooks stay in $hh/hooks, because a settings file still starts them."
  elif [ "$left" -eq 1 ]; then
    say "The hooks stay in $hh/hooks, because another agent is still installed."
  else
    while IFS=$'\t' read -r kind rel extra; do
      [ "$kind" != F ] || [ "$(agent_of "$rel")" != shared ] || remove_file "$rel"
    done <"$work/installed"
    [ "$dry" -eq 1 ] || rm -f "$state/usage.tsv" # the usage log of the sessions outside a repo
  fi
  [ ! -d "$state/backup" ] || say "Backups stay in $state/backup"
}

if [ "$mode" = install ]; then install_all; else uninstall_all; fi
[ "$dry" -eq 0 ] || say "Dry run. Nothing changed."
if [ "$problems" -gt 0 ]; then
  say "$problems problem(s). See the PROBLEM lines above."
  exit 1
fi
