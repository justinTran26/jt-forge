# shellcheck shell=bash
# Merge harness settings into a user's settings file, and take them out again.
# Usage: source this file. Needs jq. Bash 3.2 compatible.
# The settings functions read files and print JSON to stdout. They never write a file.
# A missing or empty <existing>, <current>, or <before> file counts as {}.
# A file that is not a plain JSON object (for example JSON with comments) is an error: return 1.
# <kind> is claude, gemini, or antigravity. An antigravity file (hooks.json) maps hook names to events.
# There, the whole top-level key "jt-forge" is ours, and every other key is the user's.
# SPEC: docs/SPEC.md 7.3
# Docs: https://code.claude.com/docs/en/settings
#       https://geminicli.com/docs/reference/configuration/
#       https://antigravity.google/docs/hooks

merge_error() { echo "merge: $*" >&2; }

# Shared jq functions. A harness command is a call of the entry point: .../hooks/run <agent> <hook>.
# In a group that also has a user command, only the harness command is ours.
# shellcheck disable=SC2016 # jq variables
MERGE_JQ='
def list_paths:
  if $kind == "claude" then
    [["permissions","allow"], ["permissions","ask"], ["permissions","deny"],
     ["sandbox","network","allowedDomains"]]
  else [["tools","allowed"], ["context","fileName"]] end;
def is_list($p): any(list_paths[]; . == $p);
def as_list: if . == null then [] elif type == "array" then . else [.] end;
def is_ours: ((.command? // "") | tostring) | test("/hooks/run (claude|antigravity|gemini|grok) ");
def has_ours: any(.hooks[]?; is_ours);
def user_groups:
  map(if has_ours then .hooks |= map(select(is_ours | not)) | select(.hooks != []) else . end);
def our_groups: with_entries(.value |= map(select(has_ours))) | with_entries(select(.value != []));
def check_hooks:
  if ((.hooks // {}) | type) != "object" then error("hooks is not an object")
  elif any((.hooks // {})[]; type != "array") then error("a hooks event is not a list")
  else . end;
'

# merge_kind <kind>: succeed for claude, antigravity, and gemini.
merge_kind() {
  case "$1" in
    claude | antigravity | gemini) return 0 ;;
    *)
      merge_error "unknown settings kind: $1"
      return 1
      ;;
  esac
}

# merge_load <file>: print the JSON object in a file. {} when the file is missing or empty.
merge_load() {
  if [ ! -s "$1" ]; then
    echo '{}'
    return 0
  fi
  jq -s 'if length == 1 and (.[0] | type) == "object" then .[0] else error("not one JSON object") end' \
    "$1" 2>/dev/null || {
    merge_error "$1 is not a plain JSON object (comments are not supported). Merge it by hand."
    return 1
  }
}

# merge_ours <file>: like merge_load, but the file must exist.
merge_ours() {
  [ -s "$1" ] || { merge_error "missing file: $1"; return 1; }
  merge_load "$1"
}

# merge_settings <kind> <existing-file> <ours-file>
#   Output: the merged JSON. User hooks and values stay. Our hook groups replace older harness hooks.
#   Exit:   0, or 1 when an input is not valid. Merging twice gives the same output.
merge_settings() {
  local kind="$1" ex ours
  merge_kind "$kind" || return 1
  ex=$(merge_load "$2") || return 1
  ours=$(merge_ours "$3") || return 1
  if [ "$kind" = antigravity ]; then
    jq -n --argjson ex "$ex" --argjson ours "$ours" '$ex + $ours'
    return
  fi
  # shellcheck disable=SC2016 # jq variables
  jq -n --arg kind "$kind" --argjson ex "$ex" --argjson ours "$ours" "$MERGE_JQ"'
    def merge($e; $o; $p):
      reduce ($o | keys_unsorted[]) as $k ($e;
        ($p + [$k]) as $path
        | if $path == ["hooks"] then .
          elif has($k) | not then .[$k] = $o[$k]
          elif is_list($path) then
            (.[$k] | as_list) as $have
            | ($o[$k] - $have) as $new
            | if $new == [] then . else .[$k] = $have + $new end
          elif (.[$k] | type) == "object" and ($o[$k] | type) == "object" then
            .[$k] = merge(.[$k]; $o[$k]; $path)
          else . end);
    def merge_hooks($e; $o):
      reduce (($e + $o) | keys_unsorted[]) as $ev ($e;
        (($e[$ev] // []) | user_groups) as $user
        | ($user + ($o[$ev] // [])) as $all
        | if $all == [] and ($e[$ev] // []) != [] then del(.[$ev]) else .[$ev] = $all end);
    ($ex | check_hooks) as $ex | ($ours | check_hooks) as $ours
    | merge($ex; $ours; [])
    | if ($ex | has("hooks")) or ($ours | has("hooks"))
      then .hooks = merge_hooks($ex.hooks // {}; $ours.hooks // {}) else . end
  ' || { merge_error "cannot merge $2"; return 1; }
}

# unmerge_settings <kind> <current-file> <ours-file> <before-file>
#   ours:   the settings that were installed (an older version if that is what was merged).
#   before: the user's file before the first merge. Missing when there was none.
#   Output: the current JSON without what the merge added. {} means: only our content was left.
#   Exit:   0, or 1 when an input is not valid.
unmerge_settings() {
  local kind="$1" cur ours before
  merge_kind "$kind" || return 1
  cur=$(merge_load "$2") || return 1
  ours=$(merge_ours "$3") || return 1
  before=$(merge_load "$4") || return 1
  if [ "$kind" = antigravity ]; then
    # shellcheck disable=SC2016 # jq variables
    jq -n --argjson cur "$cur" --argjson ours "$ours" --argjson before "$before" '
      reduce ($ours | keys_unsorted[]) as $k ($cur;
        if $before | has($k) then .[$k] = $before[$k] else del(.[$k]) end)'
    return
  fi
  # shellcheck disable=SC2016 # jq variables
  jq -n --arg kind "$kind" --argjson cur "$cur" --argjson ours "$ours" --argjson before "$before" "$MERGE_JQ"'
    def obj: if type == "object" then . else {} end;
    # Store a new value. Drop the key when it became empty and the user did not have it.
    def put($k; $new; $b):
      if $new != .[$k] and ($new | length) == 0 and ($b | has($k) | not) then del(.[$k])
      else .[$k] = $new end;
    def unmerge($c; $o; $b; $p):
      reduce ($o | keys_unsorted[]) as $k ($c;
        ($p + [$k]) as $path
        | if $path == ["hooks"] or (has($k) | not) then .
          elif is_list($path) then
            (.[$k] | as_list) as $have
            | ($have - ($o[$k] - ($b[$k] | as_list))) as $rest
            | if ($b | has($k)) and $rest == ($b[$k] | as_list) then .[$k] = $b[$k]
              elif $rest == $have then .
              else put($k; $rest; $b) end
          elif (.[$k] | type) == "object" and ($o[$k] | type) == "object" then
            put($k; unmerge(.[$k]; $o[$k]; ($b[$k] | obj); $path); $b)
          elif .[$k] == $o[$k] and ($b | has($k) | not) then del(.[$k])
          else . end);
    def unmerge_hooks($c; $b):
      reduce ($c | keys_unsorted[]) as $ev ($c; put($ev; ($c[$ev] | user_groups); $b));
    ($cur | check_hooks) as $cur
    | unmerge($cur; $ours; $before; [])
    | if (.hooks | type) == "object"
      then put("hooks"; unmerge_hooks(.hooks; ($before.hooks | obj)); $before) else . end
  ' || { merge_error "cannot unmerge $2"; return 1; }
}

# settings_current <kind> <existing-file> <ours-file>
#   No stdout. Exit 0 when the harness hook groups in existing equal ours. Else exit 1.
#   Other keys are not compared: the user may change them.
settings_current() {
  local kind="$1" ex ours
  merge_kind "$kind" || return 1
  ex=$(merge_load "$2") || return 1
  ours=$(merge_ours "$3") || return 1
  if [ "$kind" = antigravity ]; then
    # shellcheck disable=SC2016 # jq variables
    jq -e -n --argjson ex "$ex" --argjson ours "$ours" \
      '[$ours | keys_unsorted[] as $k | $ex[$k] == $ours[$k]] | all' >/dev/null || return 1
    return 0
  fi
  # shellcheck disable=SC2016 # jq variables
  jq -e -n --arg kind "$kind" --argjson ex "$ex" --argjson ours "$ours" "$MERGE_JQ"'
    ($ex | check_hooks | .hooks // {} | our_groups) == ($ours | .hooks // {} | our_groups)
  ' >/dev/null || return 1
}

BLOCK_START='<!-- jt-forge:start -->'
BLOCK_END='<!-- jt-forge:end -->'

# block_state <file>: print "none" or "one". Return 1 when the markers do not form one block.
block_state() {
  [ -f "$1" ] || { echo none; return 0; }
  awk -v s="$BLOCK_START" -v e="$BLOCK_END" '
    $0 == s { starts++; if (ends) bad = 1 }
    $0 == e { ends++; if (!starts) bad = 1 }
    END {
      if (!starts && !ends) print "none"
      else if (starts == 1 && ends == 1 && !bad) print "one"
      else exit 1
    }' "$1" || {
    merge_error "$1 has broken jt-forge markers. Repair it by hand."
    return 1
  }
}

# block_set <file> <text-file>
#   Put the text between the jt-forge markers. Replaces the block, or adds it at the end.
#   Creates the file (its folder must exist). Keeps the file mode and a symlink.
#   Exit 1 on broken markers or a write error.
block_set() {
  local file="$1" text="$2" state new
  [ -f "$text" ] || { merge_error "missing file: $text"; return 1; }
  state=$(block_state "$file") || return 1
  if [ "$state" = one ]; then
    new=$(awk -v s="$BLOCK_START" -v e="$BLOCK_END" -v text="$text" '
      $0 == s { print; while ((getline line < text) > 0) print line; skip = 1; next }
      $0 == e { skip = 0 }
      !skip { print }
      END { print "." }' "$file") || return 1
  else
    new=$(
      if [ -s "$file" ]; then
        awk '{ print } END { print "" }' "$file" # one blank line before the block
      fi
      echo "$BLOCK_START"
      awk '{ print }' "$text"
      echo "$BLOCK_END"
      echo "."
    ) || return 1
  fi
  # The final "." protects trailing newlines from the command substitution.
  printf '%s' "${new%.}" >"$file" || { merge_error "cannot write $file"; return 1; }
}

# block_remove <file>
#   Remove the block and the blank line that block_set put before it. No block: no change, exit 0.
#   The file stays, also when it is empty: the caller decides whether to delete it.
block_remove() {
  local file="$1" state new
  state=$(block_state "$file") || return 1
  [ "$state" = one ] || return 0
  new=$(awk -v s="$BLOCK_START" -v e="$BLOCK_END" '
    $0 == s { if (held && prev != "") print prev; held = 0; skip = 1; next }
    $0 == e { skip = 0; next }
    skip { next }
    { if (held) print prev; prev = $0; held = 1 }
    END { if (held) print prev; print "." }' "$file") || return 1
  printf '%s' "${new%.}" >"$file" || { merge_error "cannot write $file"; return 1; }
}
