#!/usr/bin/env bash
# Measure the cost of the harness: the time of one guard call, and the size of the always-on text.
# It reads this repo and writes only to a temp folder.
#
# Usage: scripts/bench.sh [--runs N] [--json]
#   --runs  calls for each number. Default: 20.
#   --json  print JSON.
# The clock is perl or python3. Without them the median is an average, and there is no slowest time.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

runs=20 json=0
usage_error() { echo "$* Use --help." >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --runs)
      [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || usage_error "--runs needs a number from 1 to 9999."
      runs="$2"
      shift
      ;;
    --json) json=1 ;;
    -h | --help) sed -n '2,8p' "$0"; exit 0 ;;
    *) usage_error "Unknown option: $1." ;;
  esac
  shift
done
command -v jq >/dev/null || { echo "jq is not installed." >&2; exit 1; }
unset CLAUDE_PROJECT_DIR GEMINI_PROJECT_DIR CURSOR_PROJECT_DIR CURSOR_VERSION GROK_HOOK_EVENT GROK_SESSION_ID HARNESS_AGENT HARNESS_HOME

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
# A denied call writes an event into the git folder. So the calls run in a scratch repo.
GIT_CONFIG_GLOBAL=/dev/null git init -q "$work/repo"
git -C "$work/repo" symbolic-ref HEAD refs/heads/feat/bench
cd "$work/repo"

clock=seconds
if perl -MTime::HiRes -e 1 2>/dev/null; then clock=perl; elif python3 -c 1 2>/dev/null; then clock=python3; fi

# time_runs <input-file> <command...>: print the time of each run in milliseconds, one per line.
time_runs() {
  local input="$1" i start
  shift
  case "$clock" in
    perl)
      # shellcheck disable=SC2016 # perl variables
      perl -MTime::HiRes=time -e '
        my ($n, $in, @cmd) = @ARGV;
        open(STDERR, ">", "/dev/null");
        for (1 .. $n) {
          my $t = time;
          my $pid = fork;
          if (!$pid) { open(STDIN, "<", $in); open(STDOUT, ">", "/dev/null"); exec @cmd or exit 127; }
          waitpid($pid, 0);
          printf "%.1f\n", (time - $t) * 1000;
        }' "$runs" "$input" "$@"
      ;;
    python3)
      python3 -c '
import subprocess, sys, time
n, path, cmd = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
for _ in range(n):
    with open(path) as f:
        t = time.perf_counter()
        subprocess.call(cmd, stdin=f, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print("%.1f" % ((time.perf_counter() - t) * 1000))' "$runs" "$input" "$@"
      ;;
    *)
      start=$SECONDS
      for ((i = 0; i < runs; i++)); do "$@" <"$input" >/dev/null 2>&1 || true; done
      echo $(((SECONDS - start) * 1000 / runs))
      ;;
  esac
}

hook_input() { # hook_input <agent> <hook> <command or path>: the documented input
  case "$1:$2" in
    claude:guard-shell) jq -n --arg v "$3" --arg d "$PWD" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$v},cwd:$d}' ;;
    claude:guard-read) jq -n --arg v "$PWD/$3" --arg d "$PWD" '{hook_event_name:"PreToolUse",tool_name:"Read",tool_input:{file_path:$v},cwd:$d}' ;;
    antigravity:guard-shell) jq -n --arg v "$3" --arg d "$PWD" '{hookEventName:"PreToolUse",toolCall:{name:"run_command",args:{CommandLine:$v}},workspacePaths:[$d],cwd:$d}' ;;
    antigravity:guard-read) jq -n --arg v "$PWD/$3" --arg d "$PWD" '{hookEventName:"PreToolUse",toolCall:{name:"read_file",args:{Path:$v}},workspacePaths:[$d],cwd:$d}' ;;
    gemini:guard-shell) jq -n --arg v "$3" --arg d "$PWD" '{hook_event_name:"BeforeTool",tool_name:"run_shell_command",tool_input:{command:$v},cwd:$d}' ;;
    gemini:guard-read) jq -n --arg v "$PWD/$3" --arg d "$PWD" '{hook_event_name:"BeforeTool",tool_name:"read_file",tool_input:{file_path:$v},cwd:$d}' ;;
    grok:guard-shell) jq -n --arg v "$3" --arg d "$PWD" '{hook_event_name:"beforeShellExecution",command:$v,cwd:$d,workspace_roots:[$d]}' ;;
    grok:guard-read) jq -n --arg v "$PWD/$3" --arg d "$PWD" '{hook_event_name:"beforeReadFile",file_path:$v,workspace_roots:[$d]}' ;;
  esac
}

# measure <agent> <hook> <normal|denied> <command or path>: add one line to the results.
measure() {
  local answer state=normal times median slowest
  hook_input "$1" "$2" "$4" >"$work/input"
  answer=$("$root/core/hooks/run" "$1" "$2" <"$work/input") || { echo "$1 $2 does not run." >&2; exit 1; }
  case "$answer" in *'"deny"'*) state=denied ;; esac
  [ "$state" = "$3" ] || { echo "$1 $2: '$4' gave the wrong answer: $answer" >&2; exit 1; }
  times=$(time_runs "$work/input" "$root/core/hooks/run" "$1" "$2" | sort -n)
  median=$(awk '{ v[NR] = $1 } END { m = int((NR + 1) / 2); print (NR % 2) ? v[m] : (v[m] + v[m + 1]) / 2 }' <<<"$times")
  slowest=$(tail -n 1 <<<"$times")
  [ "$clock" != seconds ] || slowest=null
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$median" "$slowest" >>"$work/times"
}
for agent in claude antigravity grok gemini; do
  measure "$agent" guard-shell normal "git status"
  measure "$agent" guard-shell denied "git push --force"
  measure "$agent" guard-read normal "README.md"
  measure "$agent" guard-read denied ".env"
done

# ---------- text ----------
cd "$root"
files=(template/AGENTS.md)
for f in template/rules/*.md; do
  if grep -q '^alwaysApply: true' "$f"; then files+=("$f"); fi
done
for f in "${files[@]}"; do
  printf '%s\t%s\t%s\t%s\n' "$f" $(($(wc -l <"$f"))) $(($(wc -w <"$f"))) $(($(wc -c <"$f"))) >>"$work/text"
done

# ---------- report ----------
if [ "$json" -eq 1 ]; then
  jq -n --argjson runs "$runs" --arg clock "$clock" --rawfile times "$work/times" --rawfile text "$work/text" '
    def rows: split("\n") | map(select(. != "") | split("\t"));
    ($text | rows | map({file: .[0], lines: (.[1] | tonumber), words: (.[2] | tonumber), bytes: (.[3] | tonumber)})) as $files
    | {runs: $runs, clock: $clock,
       guards: ($times | rows | map({agent: .[0], hook: .[1], kind: .[2], input: .[3],
                                     median_ms: (.[4] | tonumber), slowest_ms: (.[5] | if . == "null" then null else tonumber end)})),
       always_on_text: {files: $files, lines: ($files | map(.lines) | add), words: ($files | map(.words) | add),
                        bytes: ($files | map(.bytes) | add), tokens_estimate: (($files | map(.bytes) | add) / 4 | floor)}}'
  exit 0
fi
echo "Time of one guard call in milliseconds ($runs runs, clock: $clock)"
printf '%-12s %-12s %-7s %-17s %8s %8s\n' AGENT HOOK KIND INPUT MEDIAN SLOWEST
while IFS=$'\t' read -r agent hook kind input median slowest; do
  printf '%-12s %-12s %-7s %-17s %8s %8s\n' "$agent" "$hook" "$kind" "$input" "$median" "${slowest/null/-}"
done <"$work/times"
echo ""
echo "Text that loads on every turn in a repo that uses the template"
printf '%-40s %6s %6s %6s\n' FILE LINES WORDS BYTES
awk -F '\t' '{ printf "%-40s %6d %6d %6d\n", $1, $2, $3, $4; l += $2; w += $3; b += $4 }
  END { printf "%-40s %6d %6d %6d\nabout %d tokens (estimate: bytes divided by 4)\n", "total", l, w, b, b / 4 }' "$work/text"
