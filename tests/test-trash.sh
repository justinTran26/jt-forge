#!/usr/bin/env bash
# Tests for global/bin/trash.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root="$here/.."
# shellcheck source=lib.sh
# shellcheck source-path=SCRIPTDIR
. "$here/lib.sh"
trash="$root/global/bin/trash"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export TRASH_DIR="$tmp/bin-trash"
mkdir -p "$tmp/work/sub dir"
echo a >"$tmp/work/a.txt"
echo b >"$tmp/work/sub dir/b.txt"

out=$("$trash" "$tmp/work/a.txt" 2>&1)
check "file moved out" no "$([ -e "$tmp/work/a.txt" ] && echo yes || echo no)"
dest=$(printf '%s' "$out" | sed 's/.* -> //')
check "file kept in trash" a "$(cat "$dest")"

"$trash" "$tmp/work/sub dir" >/dev/null
check "folder with a space moved out" no "$([ -e "$tmp/work/sub dir" ] && echo yes || echo no)"
check "folder content kept" 1 "$(find "$TRASH_DIR" -name b.txt | wc -l | tr -d ' ')"

echo a2 >"$tmp/work/a.txt"
"$trash" "$tmp/work/a.txt" >/dev/null
check "same name twice: both kept" 2 "$(find "$TRASH_DIR" -name 'a.txt*' | wc -l | tr -d ' ')"

ln -s /nonexistent "$tmp/work/link"
"$trash" "$tmp/work/link" >/dev/null
check "dangling symlink moved" no "$([ -L "$tmp/work/link" ] && echo yes || echo no)"

err=$("$trash" "$tmp/work/missing" 2>&1)
check "missing path: message" yes "$(printf '%s' "$err" | grep -q 'no such file' && echo yes || echo no)"
"$trash" >/dev/null 2>&1
check "no arguments -> exit 2" 2 "$?"

# purge: an old day folder goes. A new one stays.
mkdir -p "$TRASH_DIR/2000-01-01/x" "$TRASH_DIR/not-a-date"
"$trash" --purge >/dev/null
check "purge: old day removed" no "$([ -e "$TRASH_DIR/2000-01-01" ] && echo yes || echo no)"
check "purge: other folder kept" yes "$([ -e "$TRASH_DIR/not-a-date" ] && echo yes || echo no)"
check "purge: today kept" 1 "$(find "$TRASH_DIR" -maxdepth 1 -name "$(date +%Y-%m-%d)" | wc -l | tr -d ' ')"

# fallback when the trash folder is not writable
mkdir -p "$tmp/ro"
chmod 555 "$tmp/ro"
echo c >"$tmp/work/c.txt"
if [ "$(id -u)" -ne 0 ]; then
  out=$(TRASH_DIR="$tmp/ro/trash" TMPDIR="$tmp/tmpd" bash -c 'mkdir -p "$TMPDIR"; "$1" "$2"' _ "$trash" "$tmp/work/c.txt" 2>&1)
  check "fallback to TMPDIR when not writable" yes "$(printf '%s' "$out" | grep -q "$tmp/tmpd/agent-trash" && echo yes || echo no)"
fi
chmod 755 "$tmp/ro"

finish
