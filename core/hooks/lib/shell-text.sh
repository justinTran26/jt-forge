# shellcheck shell=bash
# shellcheck disable=SC2034 # guard-shell.sh reads and sets some of these variables
# Read the text of a shell command as a shell does, for guard-shell.sh. Source this file. Do not run it.
# Nothing here runs or expands the text. Bash 3.2 compatible. No subprocesses: a guard must be fast.
#
# sh_text <text>: split the text into simple commands and call "sh_command <word>..." for each one.
# The words have no quotes. A command substitution in a word becomes "$()". sh_command can read:
#   SH_IN     the files of input redirects (< file)
#   SH_FEEDS  set it to "shell" or "script" when the command runs the text on its standard input
#   SH_ECHO   set it to the text that the command prints into a pipe
#   SH_VALUE  "?" in a command substitution. Set it to the output when it is known. It replaces "$()"
#             in the word, if the substitution has only this command.
#   SH_DEAD   1 when the command cannot run, because "false &&" or "exit &&" is in front of it.
#   SH_DIR    the current folder. A subshell gets a copy. Empty means: not known.
# The other callbacks: sh_deep (too many levels), sh_script <text> (a script for an interpreter).
#
# Text in $( ), backticks, eval, "sh -c", and a here-doc for a shell is one level deeper.
# The functions share their state in local variables of the caller (bash has dynamic scope):
#   SH_T SH_P SH_L   text, position, length      SH_B  the next characters. Short, so that each step is fast.

SH_LEVEL=0      # nested texts
SH_NEST=0       # open parentheses of all kinds
SH_SKIP=0       # 1: read the text, but do not check its commands
SH_ARRAY=0      # 1: the text is the list of an array, not a command
SH_MATH=0       # 1: the text is in (( )), where "<<" is not a here-doc
SH_BAD=0        # 1: the text is not complete, for example an open quote
SH_VALUE=""     # see above
SH_COUNT=0      # commands in this command substitution
SH_LAST_TRY=0   # 1: the second reading of a text that is not complete
SH_MAX_LEVEL=3
SH_MAX_NEST=30
sh_nl=$'\n'
sh_tab=$'\t'

sh_text() {
  local SH_T="$1" SH_P=0 SH_L=${#1} SH_B="" SH_BAD=0 SH_ARRAY=0 SH_MATH=0
  local HD_END HD_MODE HD_KIND HD_PIPE
  HD_END=() HD_MODE=() HD_KIND=() HD_PIPE=()
  sh_list ""
  if [ "$SH_BAD" -eq 1 ] && [ "$SH_LAST_TRY" -eq 0 ]; then
    # The quotes do not match. Read the text again without quotes, so that they cannot hide a command.
    local SH_LAST_TRY=1
    sh_text "${1//[\"\'\`\\]/ }"
  fi
}

# sh_nested <text>: read a text that is one level deeper.
sh_nested() {
  local SH_LEVEL=$((SH_LEVEL + 1))
  if [ "$SH_LEVEL" -gt "$SH_MAX_LEVEL" ]; then
    sh_deep
  else
    sh_text "$1"
  fi
}

sh_fill() {
  while ((${#SH_B} < 4 && SH_P < SH_L)); do
    SH_B="$SH_B${SH_T:$SH_P:400}"
    SH_P=$((SH_P + 400))
  done
}
sh_stop() { SH_B="" SH_P="$SH_L" SH_LAST_TRY=1; } # give up on the rest of the text

# sh_list <end>: read commands up to the end of the text, or up to ")".
sh_list() {
  local SH_DEAD=0 end="$1" word="" open=0 quoted=0 mode="" part ch pipe=0 pipe_text="" W SH_IN here=""
  W=() SH_IN=()
  while :; do
    ((${#SH_B} >= 4)) || sh_fill
    [ -n "$SH_B" ] || break
    part="${SH_B%%[[:space:]\'\"\\\`\$;&|()<>]*}"
    if [ -n "$part" ]; then
      if [ "$open" -eq 0 ] && [ "${part:0:1}" = "#" ]; then
        sh_comment
        continue
      fi
      word="$word$part"
      open=1
      SH_B="${SH_B:${#part}}"
      ((${#SH_B} >= 4)) || sh_fill
      [ -n "$SH_B" ] || continue
    fi
    ch="${SH_B:0:1}"
    case "$ch" in
      ' ' | "$sh_tab")
        SH_B="${SH_B:1}"
        sh_word_end
        ;;
      "'")
        SH_B="${SH_B:1}"
        sh_single
        ;;
      '"')
        SH_B="${SH_B:1}"
        open=1 quoted=1
        sh_double '"'
        ;;
      \\) sh_escape ;;
      '$')
        open=1
        case "${SH_B:1:1}" in
          "'") sh_ansi ;;
          '"') SH_B="${SH_B:1}" ;;
          '(') sh_subst ;;
          *)
            word="$word\$"
            SH_B="${SH_B:1}"
            ;;
        esac
        ;;
      '`')
        open=1
        sh_backtick ""
        ;;
      '<' | '>') sh_redirect ;;
      '(') sh_paren ;;
      ')')
        SH_B="${SH_B:1}"
        if [ "$end" = ")" ]; then
          sh_finish ";"
          return 0
        fi
        sh_word_end
        [ "${#W[@]}" -ne 1 ] || W=() # a pattern of "case"
        sh_finish ";"
        ;;
      ';')
        SH_B="${SH_B:1}"
        sh_finish ";"
        ;;
      '&')
        case "$SH_B" in
          '&>>'*) SH_B="${SH_B:3}"; sh_word_end; mode=out ;;
          '&>'*) SH_B="${SH_B:2}"; sh_word_end; mode=out ;;
          '&&'*) SH_B="${SH_B:2}"; sh_finish "&&" ;;
          *) SH_B="${SH_B:1}"; sh_finish ";" ;;
        esac
        ;;
      '|')
        case "$SH_B" in
          '||'*) SH_B="${SH_B:2}"; sh_finish ";" ;;
          '|&'*) SH_B="${SH_B:2}"; sh_finish "|" ;;
          *) SH_B="${SH_B:1}"; sh_finish "|" ;;
        esac
        ;;
      "$sh_nl")
        SH_B="${SH_B:1}"
        sh_finish newline
        [ "${#HD_END[@]}" -eq 0 ] || sh_here_docs
        ;;
      *) # other white space
        SH_B="${SH_B:1}"
        sh_word_end
        ;;
    esac
  done
  [ -z "$end" ] || SH_BAD=1
  sh_finish ";"
}

# ---------- parts of sh_list. They change its local variables. ----------

sh_word_end() {
  [ "$open" -eq 1 ] || return 0
  case "$mode" in
    "") W+=("$word") ;;
    in) SH_IN+=("$word") ;;
    string) here="$here$sh_nl$word" ;;
    doc*)
      HD_END+=("$word")
      HD_MODE+=("$mode$quoted")
      HD_KIND+=("")
      HD_PIPE+=("$SH_NEST.$pipe")
      ;;
  esac
  word="" open=0 quoted=0 mode=""
}

sh_finish() { # sh_finish <";" | "&&" | "|" | newline>
  local SH_FEEDS="" SH_ECHO="" i
  sh_word_end
  mode=""
  if [ "${#W[@]}" -eq 0 ] && [ "${#SH_IN[@]}" -eq 0 ]; then
    [ "$1" = newline ] || pipe_text="" SH_DEAD=0 # a line end after "|" or "&&" changes nothing
    return 0
  fi
  if [ "$SH_SKIP$SH_ARRAY" = 00 ]; then
    SH_COUNT=$((SH_COUNT + 1))
    sh_command ${W[@]+"${W[@]}"}
    if [ -n "$SH_FEEDS" ]; then
      sh_feed "$SH_FEEDS" "$here$sh_nl$pipe_text"
      i=0
      while [ "$i" -lt "${#HD_END[@]}" ]; do
        [ "${HD_PIPE[$i]}" != "$SH_NEST.$pipe" ] || HD_KIND[i]="$SH_FEEDS"
        i=$((i + 1))
      done
    fi
  fi
  if [ "$1" = "|" ]; then
    [ -z "$SH_ECHO$here" ] || pipe_text="$SH_ECHO$here"
  else
    pipe=$((pipe + 1))
    pipe_text=""
  fi
  case "$1$SH_DEAD:${W[*]-}" in "&&1:"* | "&&0:false" | "&&0:exit" | "&&0:exit "*) SH_DEAD=1 ;; *) SH_DEAD=0 ;; esac
  W=() SH_IN=() here=""
}

sh_feed() { # sh_feed <shell|script> <text>: check a text that a program reads from its input
  local SH_DIR="$SH_DIR"
  [ -n "${2//$sh_nl/}" ] || return 0
  if [ "$1" = shell ]; then sh_nested "$2"; else sh_script "$2"; fi
}

sh_comment() {
  while [[ "$SH_B" != *"$sh_nl"* ]]; do
    SH_B=""
    sh_fill
    [ -n "$SH_B" ] || return 0
  done
  SH_B="$sh_nl${SH_B#*"$sh_nl"}"
}

sh_single() {
  open=1 quoted=1
  while [[ "$SH_B" != *\'* ]]; do
    word="$word$SH_B"
    SH_B=""
    sh_fill
    if [ -z "$SH_B" ]; then SH_BAD=1; return 0; fi
  done
  word="$word${SH_B%%\'*}"
  SH_B="${SH_B#*\'}"
}

sh_escape() { # a backslash outside quotes
  local next="${SH_B:1:1}"
  SH_B="${SH_B:2}"
  if [ -z "$next" ]; then SH_BAD=1; return 0; fi
  [ "$next" != "$sh_nl" ] || return 0 # the shell joins the two lines
  word="$word$next"
  open=1 quoted=1
}

sh_double() { # sh_double <'"'|"">: read quoted text. With "", read the body of a here-doc.
  local part next
  while :; do
    ((${#SH_B} >= 4)) || sh_fill
    if [ -z "$SH_B" ]; then
      [ -z "$1" ] || SH_BAD=1
      return 0
    fi
    part="${SH_B%%[\"\\\`\$]*}"
    if [ -n "$part" ]; then
      word="$word$part"
      SH_B="${SH_B:${#part}}"
      ((${#SH_B} >= 4)) || sh_fill
    fi
    case "$SH_B" in
      '"'*)
        SH_B="${SH_B:1}"
        [ -z "$1" ] || return 0
        ;;
      \\*)
        next="${SH_B:1:1}"
        SH_B="${SH_B:2}"
        case "$next" in
          '"' | \\ | '$' | '`') word="$word$next" ;;
          "$sh_nl") ;;
          *) word="$word\\$next" ;;
        esac
        ;;
      '`'*) sh_backtick '"' ;;
      "\$("*) sh_subst ;;
      '$'*)
        word="$word\$"
        SH_B="${SH_B:1}"
        ;;
    esac
  done
}

sh_ansi() { # $'...'
  local text="" part next
  SH_B="${SH_B:2}"
  quoted=1
  while :; do
    ((${#SH_B} >= 4)) || sh_fill
    if [ -z "$SH_B" ]; then SH_BAD=1; break; fi
    part="${SH_B%%[\'\\]*}"
    text="$text$part"
    SH_B="${SH_B:${#part}}"
    ((${#SH_B} >= 4)) || sh_fill
    case "$SH_B" in
      "'"*) SH_B="${SH_B:1}"; break ;;
      \\*)
        next="${SH_B:1:1}"
        SH_B="${SH_B:2}"
        case "$next" in "'" | '"') text="$text$next" ;; *) text="$text\\$next" ;; esac
        ;;
    esac
  done
  printf -v text '%b' "$text"
  word="$word$text"
}

sh_backtick() { # sh_backtick <'"' when it is in double quotes>
  local text="" part next SH_DIR="$SH_DIR" SH_VALUE="?" SH_COUNT=0
  SH_B="${SH_B:1}"
  while :; do
    ((${#SH_B} >= 4)) || sh_fill
    if [ -z "$SH_B" ]; then SH_BAD=1; break; fi
    part="${SH_B%%[\`\\]*}"
    text="$text$part"
    SH_B="${SH_B:${#part}}"
    ((${#SH_B} >= 4)) || sh_fill
    case "$SH_B" in
      '`'*) SH_B="${SH_B:1}"; break ;;
      \\*)
        next="${SH_B:1:1}"
        SH_B="${SH_B:2}"
        case "$next$1" in '`'* | \\* | '$'* | '""') text="$text$next" ;; *) text="$text\\$next" ;; esac
        ;;
    esac
  done
  word="$word\$()"
  [ "$SH_SKIP" -eq 1 ] || sh_nested "$text"
  sh_value
}

sh_value() { # put the known output of a command substitution in the word
  case "$SH_COUNT:$SH_VALUE" in "1:?" | 1:) ;; 1:*) word="${word%???}$SH_VALUE" ;; esac
}

sh_subst() { # "$(", "<(", or ">(": read the commands in the parentheses
  local SH_LEVEL=$((SH_LEVEL + 1)) SH_SKIP="$SH_SKIP" SH_DIR="$SH_DIR" SH_ARRAY=0 SH_MATH=0
  local SH_VALUE="" SH_COUNT=0
  case "$SH_B" in '$'*) SH_VALUE="?" ;; esac
  word="$word\$()"
  open=1
  SH_B="${SH_B:2}"
  if [ "$SH_LEVEL" -gt "$SH_MAX_LEVEL" ] && [ "$SH_SKIP" -eq 0 ]; then
    sh_deep
    SH_SKIP=1
  fi
  sh_inside
  sh_value
}

sh_paren() { # "(": a subshell, or a list such as a=(x y)
  local SH_ARRAY="$SH_ARRAY" SH_DIR="$SH_DIR"
  case "$open$word" in
    1*=) SH_ARRAY=1 ;;
    *) sh_finish ";" ;;
  esac
  SH_B="${SH_B:1}"
  sh_inside
}

sh_inside() { # read up to the ")" that belongs to an open "("
  local SH_NEST=$((SH_NEST + 1)) SH_MATH="$SH_MATH"
  if [ "$SH_NEST" -gt "$SH_MAX_NEST" ]; then
    sh_deep
    sh_stop
    return 0
  fi
  ((${#SH_B} >= 4)) || sh_fill
  if [ "${SH_B:0:1}" = "(" ]; then SH_MATH=1; fi # "((": here "<<" is not a here-doc
  sh_list ")"
}

sh_redirect() {
  if [ "$open$quoted" = 10 ] && [[ "$word" != *[!0-9]* ]]; then
    word="" open=0 # the number of a file, as in 2>
  else
    sh_word_end
  fi
  if [ "$SH_MATH" -eq 1 ]; then
    SH_B="${SH_B:1}"
    return 0
  fi
  case "$SH_B" in
    '<<<'*) SH_B="${SH_B:3}"; mode=string ;;
    '<<-'*) SH_B="${SH_B:3}"; mode=doc- ;;
    '<<'*) SH_B="${SH_B:2}"; mode=doc ;;
    '<('* | '>('*) sh_subst ;;
    '<>'*) SH_B="${SH_B:2}"; mode=in ;;
    '<&'* | '>>'* | '>|'* | '>&'*) SH_B="${SH_B:2}"; mode=out ;;
    '<'*) SH_B="${SH_B:1}"; mode=in ;;
    *) SH_B="${SH_B:1}"; mode=out ;;
  esac
}

sh_here_docs() { # read the bodies of the here-docs that the last line started
  local i=0 rest body last count=${#HD_END[@]}
  while [ "$i" -lt "$count" ]; do
    rest="$sh_nl$SH_B${SH_T:$SH_P}$sh_nl"
    last="${HD_END[$i]}"
    case "${HD_MODE[$i]}" in
      doc-*) while [[ "$rest" == *"$sh_nl$sh_tab"* ]]; do rest="${rest//$sh_nl$sh_tab/$sh_nl}"; done ;;
    esac
    if [[ "$rest" == *"$sh_nl$last$sh_nl"* ]]; then
      body="${rest%%"$sh_nl$last$sh_nl"*}"
      rest="${rest#*"$sh_nl$last$sh_nl"}"
    elif [ "$end" = ")" ] && [[ "$rest" == *"$sh_nl$last)"* ]]; then
      body="${rest%%"$sh_nl$last)"*}"
      rest=")${rest#*"$sh_nl$last)"}"
    else # the text ends before the here-doc does
      body="$rest"
      rest=""
    fi
    SH_T="$rest" SH_P=0 SH_L=${#rest} SH_B=""
    if [ "$SH_SKIP" -eq 0 ]; then
      case "${HD_MODE[$i]}" in *0) sh_here_expand "$body" ;; esac
      [ -z "${HD_KIND[$i]}" ] || sh_feed "${HD_KIND[$i]}" "$body"
    fi
    i=$((i + 1))
  done
  HD_END=() HD_MODE=() HD_KIND=() HD_PIPE=()
}

sh_here_expand() { # the shell runs $( ) and backticks in a here-doc without quotes
  case "$1" in *"\$("* | *'`'*) ;; *) return 0 ;; esac
  local SH_T="$1" SH_P=0 SH_L=${#1} SH_B="" word="" open=0 quoted=0
  local HD_END HD_MODE HD_KIND HD_PIPE
  HD_END=() HD_MODE=() HD_KIND=() HD_PIPE=()
  sh_double ""
}
