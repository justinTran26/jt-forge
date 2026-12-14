#!/usr/bin/env bash
# Install the jt-forge global files into ~/.cursor.
#
# Usage: scripts/install-global.sh [--dry-run] [--uninstall]
#   --dry-run    show what would happen. Change nothing.
#   --uninstall  remove the files this script installed. Restore the files it replaced.
#
# Safe to run again (idempotent). Before it replaces any file, it saves a copy in
# ~/.cursor/.jt-forge/backup/<timestamp>/. An existing mcp.json is never replaced:
# merge it by hand. user-rules.md and global-ignore.txt are NOT installed: paste them
# into Cursor Settings.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src="$here/../global"
dest="${HOME}/.cursor"
state="$dest/.jt-forge"
manifest="$state/manifest"
dry=0
mode=install

for a in "$@"; do
  case "$a" in
    --dry-run) dry=1 ;;
    --uninstall) mode=uninstall ;;
    -h | --help)
      sed -n '2,11p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $a" >&2
      exit 2
      ;;
  esac
done

say() { printf '%s\n' "$*"; }
tag=""
[ "$dry" -eq 0 ] || tag="[dry-run] "

in_manifest() { [ -f "$manifest" ] && grep -qxF "$1" "$manifest"; }
add_manifest() {
  [ "$dry" -eq 0 ] || return 0
  mkdir -p "$state"
  printf '%b\n' "$1" >>"$manifest"
}

install_all() {
  command -v jq >/dev/null || say "WARNING: jq is not installed. The hooks need jq. Install it first."
  [ -d "$src" ] || {
    echo "Missing folder: $src" >&2
    exit 1
  }
  stamp=$(date +%Y%m%d-%H%M%S)
  backup_root="$state/backup/$stamp"
  files=()
  while IFS= read -r f; do files+=("$f"); done < <(cd "$src" && find . -type f ! -name user-rules.md ! -name global-ignore.txt | sed 's|^\./||' | sort)
  for rel in "${files[@]}"; do
    s="$src/$rel"
    d="$dest/$rel"
    owned=0
    in_manifest "$(printf 'F\t%s' "$rel")" && owned=1
    if [ ! -e "$d" ]; then
      say "$tag""install  $rel"
      if [ "$dry" -eq 0 ]; then
        mkdir -p "$(dirname "$d")"
        cp -p "$s" "$d"
        [ "$owned" -eq 1 ] || add_manifest "F\t$rel"
      fi
    elif cmp -s "$s" "$d"; then
      say "$tag""same     $rel"
    elif [ "$rel" = "mcp.json" ] && [ "$owned" -eq 0 ]; then
      say "$tag""skip     $rel (file exists). Merge by hand from: $s"
    else
      say "$tag""update   $rel (old copy goes to $backup_root/$rel)"
      if [ "$dry" -eq 0 ]; then
        mkdir -p "$backup_root/$(dirname "$rel")" "$(dirname "$d")"
        cp -p "$d" "$backup_root/$rel"
        cp -p "$s" "$d"
        if [ "$owned" -eq 0 ]; then
          add_manifest "B\t$rel\t$backup_root/$rel"
          add_manifest "F\t$rel"
        fi
      fi
    fi
  done
  say ""
  say "Next steps (by hand):"
  say "  1. Paste $src/user-rules.md into Cursor Settings, User Rules."
  say "  2. Paste $src/global-ignore.txt into Cursor Settings, global ignore patterns."
  say "  3. Set the GITHUB_MCP_TOKEN environment variable (read-only token) before you use the github MCP server."
}

remove_empty_dirs() {
  local dir="$1"
  while [ "$dir" != "$dest" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do
    rmdir "$dir" 2>/dev/null || break
    dir=$(dirname "$dir")
  done
}

uninstall_all() {
  if [ ! -f "$manifest" ]; then
    say "Nothing to uninstall: no manifest at $manifest"
    return 0
  fi
  stamp=$(date +%Y%m%d-%H%M%S)
  entries=$(cat "$manifest")
  while IFS=$'\t' read -r kind rel extra; do
    [ "$kind" = "F" ] || continue
    d="$dest/$rel"
    bak=$(awk -F'\t' -v r="$rel" '$1=="B" && $2==r {print $3}' "$manifest")
    if [ -n "$bak" ] && [ -f "$bak" ]; then
      say "$tag""restore  $rel (from $bak)"
      if [ "$dry" -eq 0 ]; then
        mkdir -p "$(dirname "$d")"
        cp -p "$bak" "$d"
      fi
    elif [ -e "$d" ]; then
      if [ -f "$src/$rel" ] && ! cmp -s "$src/$rel" "$d"; then
        say "$tag""remove   $rel (it was edited: copy saved in $state/backup/uninstall-$stamp/$rel)"
        if [ "$dry" -eq 0 ]; then
          mkdir -p "$state/backup/uninstall-$stamp/$(dirname "$rel")"
          cp -p "$d" "$state/backup/uninstall-$stamp/$rel"
        fi
      else
        say "$tag""remove   $rel"
      fi
      if [ "$dry" -eq 0 ]; then
        rm -f "$d"
        remove_empty_dirs "$(dirname "$d")"
      fi
    else
      say "$tag""gone     $rel"
    fi
    : "$extra"
  done <<<"$entries"
  if [ "$dry" -eq 0 ]; then
    rm -f "$manifest"
    say "Manifest removed. Backups stay in $state/backup"
  fi
}

if [ "$mode" = "install" ]; then install_all; else uninstall_all; fi
