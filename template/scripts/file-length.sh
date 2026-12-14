#!/usr/bin/env bash
# Warn about source files that are too long. Long files are hard to read and to review.
# Usage: scripts/file-length.sh [--max N] [--strict] <dir> <ext>...
#   --max     line limit (default 400)
#   --strict  exit 1 when a file is too long (default: warn only, exit 0)
# Example: scripts/file-length.sh --max 400 backend py
set -euo pipefail
max=400
strict=0
while [ $# -gt 0 ]; do
  case "$1" in
    --max) max="$2"; shift 2 ;;
    --strict) strict=1; shift ;;
    *) break ;;
  esac
done
[ $# -ge 2 ] || { echo "usage: file-length.sh [--max N] [--strict] <dir> <ext>..." >&2; exit 2; }
dir="$1"
shift
pattern=""
for e in "$@"; do pattern="$pattern|\.$e"; done
pattern="(${pattern#|})$"

list() {
  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    (cd "$dir" && git ls-files -co --exclude-standard)
  else
    (cd "$dir" && find . -type f ! -path '*/node_modules/*' ! -path '*/.venv/*' ! -path '*/.git/*' | sed 's|^\./||')
  fi
}

long=0
while IFS= read -r f; do
  [ -f "$dir/$f" ] || continue
  n=$(wc -l <"$dir/$f" | tr -d ' ')
  if [ "$n" -gt "$max" ]; then
    echo "WARN file-length: $dir/$f has $n lines (max $max)"
    long=$((long + 1))
  fi
done < <(list | grep -E "$pattern" || true)

echo "file-length: $long file(s) over $max lines"
[ "$strict" -eq 0 ] || [ "$long" -eq 0 ]
