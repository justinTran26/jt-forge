# shellcheck shell=bash
# The names of secret files, for guard-read.sh and guard-shell.sh. Source this file. Do not run it.
# The ignore files and the deny list of the claude adapter hold the same names
# (tests/test-adapters.sh compares them). Bash 3.2 compatible. No subprocesses.

# is_secret_name <file name>: succeed for the name of a secret file, in any letter case.
is_secret_name() {
  local rc=1
  case "$1" in .env.example | .env.sample | .env.template) return 1 ;; esac
  shopt -s nocasematch
  case "$1" in
    .env | .env.* | *.pem | *.key | id_rsa | id_rsa.* | id_ed25519 | id_ed25519.* | *.p8 | *.p12 | *.jks | *.mobileprovision | credentials.json | secrets.json | *.keystore) rc=0 ;;
  esac
  shopt -u nocasematch
  return "$rc"
}

secret_samples=".env .env.local x.pem x.key id_rsa id_ed25519 x.p8 x.p12 x.jks x.mobileprovision credentials.json secrets.json x.keystore"
# A pattern that also matches one of these names is a broad read, such as "*" or "*.json".
# The dot file here is not .eslintrc or .editorconfig: these would let ".e*" through.
neutral_samples="zz-neutral-file.txt package.json .gitignore index.ts main.py notes.md logo.png"

# is_secret_glob <pattern>: succeed when the pattern asks for secret names and is not a broad read.
is_secret_glob() {
  local s rc=1
  case "$1" in *[*?[\\\(]*) ;; *) return 1 ;; esac
  case "$1" in .env.example | .env.sample | .env.template) return 1 ;; esac
  shopt -s nocasematch
  for s in $secret_samples; do
    # shellcheck disable=SC2053 # the right side is a pattern
    if [[ "$s" == $1 ]]; then rc=0; break; fi
  done
  if [ "$rc" -eq 0 ]; then
    for s in $neutral_samples; do
      # shellcheck disable=SC2053
      if [[ "$s" == $1 ]]; then rc=1; break; fi
    done
  fi
  shopt -u nocasematch
  return "$rc"
}

# is_secret_path <path>: succeed for a folder of keys and for each path in it, and for a secret name.
# In .ssh, these are not secret: public keys, known_hosts, and config.
secret_folder_re='(^|[/:=@])\.([sS][sS][hH]|[aA][wW][sS]|[gG][nN][uU][pP][gG])(/|$)'
ssh_public_re='(^|[/:=@])\.[sS][sS][hH]/(.*/)?([^/]*\.pub|known_hosts|config)$'
is_secret_path() {
  if [[ "$1" =~ $secret_folder_re ]]; then
    [[ "$1" =~ $ssh_public_re ]] || return 0
    return 1
  fi
  is_secret_name "${1##*/}"
}

# secret_entry <path or pattern>: succeed when one form of {a,b} names a secret file or folder.
# Set SECRET_NAME to the last part of that form. A pattern with too many forms counts as secret,
# because a guard cannot check it in the time limit.
secret_entry() {
  local todo i=0 item list before after re='^(.*)\{([^{}]*,[^{}]*)\}(.*)$'
  todo=("$1")
  while [ "$i" -lt "${#todo[@]}" ]; do
    if [ "$i" -ge 200 ]; then SECRET_NAME="$1"; return 0; fi
    item="${todo[$i]}"
    i=$((i + 1))
    if [[ "$item" == *"{"*,*"}"* && "$item" =~ $re ]]; then
      before="${BASH_REMATCH[1]}" list="${BASH_REMATCH[2]}," after="${BASH_REMATCH[3]}"
      while [ -n "$list" ]; do
        todo+=("$before${list%%,*}$after")
        list="${list#*,}"
      done
      continue
    fi
    while [[ "$item" == ?*/ ]]; do item="${item%/}"; done
    SECRET_NAME="${item##*/}"
    if is_secret_path "$item"; then return 0; fi
    if is_secret_glob "$SECRET_NAME" && ! [[ "$item" =~ $ssh_public_re ]]; then return 0; fi
  done
  return 1
}
