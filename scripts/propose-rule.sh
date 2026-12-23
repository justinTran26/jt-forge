#!/usr/bin/env bash
# Open a pull request to jt-forge that adds or changes one rule. Never commits to main. Never merges.
#
# Usage: scripts/propose-rule.sh --scope SCOPE --rule TEXT --body-file FILE [options]
#        scripts/propose-rule.sh --patch FILE --title TEXT --body-file FILE [options]
#   --scope      where the rule line goes: global, template, stack:expo-rn, or stack:fastapi
#   --rule       the rule as one line. It is added as "- TEXT" to the file of the scope.
#   --remove     an exact line to remove in the same PR (merge or drop a stale rule). Can repeat.
#   --patch      a unified diff (relative to the jt-forge root) to apply. Use it for compound proposals.
#   --title      PR title and commit message, as a Conventional Commit. Default: "docs(rules): TEXT".
#   --slug       branch name part. Default: made from the title. The branch is rule/<slug>.
#   --body-file  PR text. It must have the sections of scripts/rule-pr-template.md.
#   --dry-run    show the change and the PR text. Change nothing.
#   --no-push    commit on the new branch. Do not push. Do not open a PR.
#
# The jt-forge clone: $JT_FORGE_DIR, else ~/jt-forge, else ~/code/jt-forge.
# The commit uses the owner identity in .harness/owner.env of the clone.
# The change also updates the generated plugin files (scripts/build.sh).
# The guard hook asks the user before this script runs (push and gh pr create).
# The PR is public: the script stops if the text has a local path, an email, or a token.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
scope="" rule="" patch="" title="" slug="" body="" dry=0 nopush=0
removes=()
while [ $# -gt 0 ]; do
  case "$1" in
    --scope) scope="$2"; shift ;;
    --rule) rule="$2"; shift ;;
    --remove) removes+=("$2"); shift ;;
    --patch) patch="$2"; shift ;;
    --title) title="$2"; shift ;;
    --slug) slug="$2"; shift ;;
    --body-file) body="$2"; shift ;;
    --dry-run) dry=1 ;;
    --no-push) nopush=1 ;;
    -h | --help)
      sed -n '2,22p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

die() { echo "propose-rule: $*" >&2; exit 1; }

# ---- Inputs ----
[ -n "$rule" ] || [ -n "$patch" ] || die "give --rule or --patch. Use --help."
[ -n "$body" ] && [ -f "$body" ] || die "give --body-file with the PR text (see scripts/rule-pr-template.md)."
[ -z "$patch" ] || [ -f "$patch" ] || die "patch file not found: $patch"
case "$rule" in *$'\n'*) die "the rule must be one line." ;; esac
[ "${#rule}" -le 200 ] || die "the rule is longer than 200 characters. Make it shorter."
[ -n "$rule" ] || [ -n "$title" ] || die "give --title with --patch."
if [ -z "$title" ]; then
  # Conventional Commit subject: no capital first letter (unless an acronym), no full stop at the end.
  subj="${rule%.}"
  case "${subj:1:1}" in [a-z\ ]) subj="$(printf '%s' "${subj:0:1}" | tr '[:upper:]' '[:lower:]')${subj:1}" ;; esac
  title="docs(rules): $subj"
fi
title=$(printf '%s' "$title" | cut -c1-72)
if ! grep -qE '^(build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test)(\([a-z0-9._-]+\))?!?: [^[:space:]]' <<<"$title"; then
  die "the title must be a Conventional Commit, for example 'docs(rules): use named exports'. Got: $title"
fi
abs() { (cd "$(dirname "$1")" && printf '%s/%s' "$(pwd)" "$(basename "$1")"); }
body=$(abs "$body")
[ -z "$patch" ] || patch=$(abs "$patch")

# PR contract: Why, What changed, Verification proof, Risk and rollback. Research and criticism are the proof.
while IFS= read -r s; do
  grep -qx "${s}[[:space:]]*" "$body" || die "the PR text has no '$s' heading (see scripts/rule-pr-template.md)."
done <<'EOF'
## Why
## What changed
## Verification proof
### Research
### Criticism
## Risk and rollback
EOF

# The PR is public. Stop on local paths, personal emails, and tokens.
private_check() { # private_check <label> <file>
  local hits h scrubbed
  hits=$(grep -nE '/Users/[^[:space:]]|/home/[A-Za-z0-9_]|/workspace/|[A-Za-z]:\\Users\\|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[abprs]-|-----BEGIN' "$2" || true)
  scrubbed=$(sed -E 's#(~|\$\{?HOME\}?)/(\.claude|\.cursor|\.gemini|\.harness|jt-forge|code/jt-forge)([[:space:]/.,;:)"'"'"'`]|$)#\3#g' "$2")
  h=$(printf '%s\n' "$scrubbed" | grep -nE '(^|[[:space:]"'"'"'(=`])(~|\$\{?HOME\}?)/' || true)
  [ -z "$h" ] || hits="${hits}${hits:+$'\n'}${h}"
  h=$(grep -noE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$2" | grep -vE '@users\.noreply\.github\.com$|@example\.(com|org)$' || true)
  [ -z "$h" ] || hits="${hits}${hits:+$'\n'}${h}"
  [ -z "$hits" ] || die "$1 has private data (local path, email, or token). Remove it. Lines: $(printf '%s' "$hits" | cut -d: -f1 | sort -u | tr '\n' ' ')"
  if command -v gitleaks >/dev/null 2>&1; then
    gitleaks stdin --no-banner --redact <"$2" >/dev/null 2>&1 || die "gitleaks found a secret in $1."
  fi
}
tmpd=$(mktemp -d)
trap 'rm -rf "$tmpd"' EXIT
{ printf '%s\n' "$rule" "$title"; for r in "${removes[@]+"${removes[@]}"}"; do printf '%s\n' "$r"; done; } >"$tmpd/text"
private_check "the PR text" "$body"
private_check "the rule" "$tmpd/text"
[ -z "$patch" ] || private_check "the patch" "$patch"

if [ -z "$slug" ]; then
  slug=$(printf '%s' "$title" | tr '[:upper:]' '[:lower:]' | sed -e 's/^rule:[[:space:]]*//' -e 's/^[a-z]\{1,\}\(([^)]*)\)\{0,1\}!\{0,1\}:[[:space:]]*//')
fi
slug=$(printf '%s' "$slug" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-//' | cut -c1-40 | sed 's/-$//')
[ -n "$slug" ] || die "could not make a branch name. Give --slug."
branch="rule/$slug"

# ---- The jt-forge clone ----
is_clone() {
  [ -d "$1" ] && [ -f "$1/core/rules/user-rules.md" ] && [ -f "$1/scripts/propose-rule.sh" ] &&
    git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1
}
dir="${JT_FORGE_DIR:-}"
if [ -z "$dir" ]; then
  for d in "$HOME/jt-forge" "$HOME/code/jt-forge"; do
    if is_clone "$d"; then dir="$d"; break; fi
  done
fi
if ! { [ -n "$dir" ] && is_clone "$dir"; }; then
  die "no jt-forge clone found. Set JT_FORGE_DIR, or clone it to ~/jt-forge: git clone https://github.com/justinTran26/jt-forge ~/jt-forge"
fi
cd "$dir"
[ -z "$(git status --porcelain)" ] || die "the jt-forge clone has uncommitted changes. Commit or stash them first."

envval() { sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" .harness/owner.env 2>/dev/null | head -n 1; }
owner_name=$(envval OWNER_NAME)
owner_email=$(envval OWNER_EMAIL)
[ -n "$owner_name" ] && [ -n "$owner_email" ] || die "no OWNER_NAME and OWNER_EMAIL in .harness/owner.env of the clone."

target=""
if [ -n "$rule" ]; then
  case "$scope" in
    global) target="core/rules/user-rules.md" ;;
    template) target="template/rules/00-core.md" ;;
    stack:*)
      s="${scope#stack:}"
      [ -d "stacks/$s/rules" ] || die "unknown stack: $s"
      target=$(find "stacks/$s/rules" -name '*.md' | sort | head -n 1)
      [ -n "$target" ] || die "stack $s has no rule file."
      ;;
    *) die "give --scope: global, template, stack:expo-rn, or stack:fastapi." ;;
  esac
fi

# build_plugin <root>: update the generated files of the Claude Code plugin.
# The scripts come from before the patch, so a patch cannot run its own code here.
build_plugin() {
  local gen="adapters/claude/plugin"
  cp -R "$1/core" "$1/adapters" "$tmpd/build/"
  "$tmpd/build/scripts/build.sh" >/dev/null || die "scripts/build.sh failed."
  if ! diff -r "$tmpd/build/$gen" "$1/$gen" >/dev/null 2>&1; then
    rm -rf "${1:?}/${gen:?}"
    cp -R "$tmpd/build/$gen" "$1/$gen"
  fi
}

# apply_change <root>: change the files under <root>.
apply_change() {
  local root="$1" r
  [ -z "$target" ] || [ -f "$root/$target" ] || die "$target is not on main."
  mkdir -p "$tmpd/build"
  cp -R "$root/scripts" "$tmpd/build/scripts"
  if [ -n "$patch" ]; then
    ! grep -qE '^(new file mode|new mode) 120000' "$patch" || die "the patch adds a symlink."
    git -C "$root" apply --check "$patch" 2>/dev/null || die "the patch does not apply to main."
    git -C "$root" apply "$patch"
  fi
  if [ -n "$rule" ]; then
    ! grep -qxF -- "- $rule" "$root/$target" || die "the rule is already in $target."
    for r in "${removes[@]+"${removes[@]}"}"; do
      grep -qxF -- "$r" "$root/$target" || die "line to remove not found in $target: $r"
      LINE="$r" awk '$0 != ENVIRON["LINE"]' "$root/$target" >"$root/$target.tmp"
      mv "$root/$target.tmp" "$root/$target"
    done
    printf -- '- %s\n' "$rule" >>"$root/$target"
  fi
  build_plugin "$root"
}

bt='`'
compose_body() {
  cat "$body"
  echo ""
  echo "---"
  printf 'Branch: %s%s%s. Target: %s%s%s.\n' "$bt" "$branch" "$bt" "$bt" "${target:-patch}" "$bt"
  printf 'Opened by %sscripts/propose-rule.sh%s (remember or compound skill). The owner reviews and merges. After the merge, run %sscripts/sync-global.sh%s to install the rule.\n' "$bt" "$bt" "$bt" "$bt"
}

# ---- Dry run: work on a temporary copy of main ----
if [ "$dry" -eq 1 ]; then
  git fetch -q origin main 2>/dev/null || echo "WARNING: git fetch failed. Using the local origin/main."
  trap 'git worktree remove --force "$tmpd/wt" >/dev/null 2>&1 || true; rm -rf "$tmpd"' EXIT
  git worktree add -q --detach "$tmpd/wt" origin/main
  apply_change "$tmpd/wt"
  echo "== Branch: $branch"
  echo "== Title:  $title"
  echo "== Change:"
  git -C "$tmpd/wt" diff
  echo "== PR text:"
  compose_body
  git worktree remove --force "$tmpd/wt"
  echo "propose-rule: dry run. Nothing changed."
  exit 0
fi

# ---- Real run ----
git fetch -q origin main || die "git fetch origin main failed."
! git show-ref --verify --quiet "refs/heads/$branch" || die "branch $branch exists. Give another --slug."
! git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1 || die "branch $branch exists on origin. Give another --slug."
start=$(git rev-parse --abbrev-ref HEAD)
committed=0
published=0
cleanup() {
  if [ "$published" -eq 0 ]; then
    if [ "$committed" -eq 0 ]; then
      git reset -q --hard 2>/dev/null || true
      git clean -fdq 2>/dev/null || true
    fi
    git switch -q "$start" 2>/dev/null || true
    if [ "$nopush" -eq 0 ] || [ "$committed" -eq 0 ]; then
      git branch -q -D "$branch" 2>/dev/null || true
    fi
  fi
}
git switch -q -c "$branch" origin/main
trap 'cleanup; rm -rf "$tmpd"' EXIT
apply_change .
"$here/rule-budget.sh" . || true
git add -A
git -c user.name="$owner_name" -c user.email="$owner_email" commit -q -m "$title"
committed=1

if [ "$nopush" -eq 1 ]; then
  git switch -q "$start"
  published=1
  echo "propose-rule: committed on $branch. Not pushed (--no-push)."
  exit 0
fi
compose_body >"$tmpd/body.md"
git push -q -u origin "$branch"
url=$(gh pr create --base main --head "$branch" --title "$title" --body-file "$tmpd/body.md")
git switch -q "$start"
published=1
echo "propose-rule: opened $url"
echo "Review and merge it on GitHub. Then run: scripts/sync-global.sh"
