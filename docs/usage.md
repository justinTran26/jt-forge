# Usage log and report

jt-forge records how each agent session went. You do nothing for this. The hooks write the records, and a hook runs outside the model. So the log uses no model tokens.

Use the report to answer questions such as these:

- How many tokens does each agent use in this repo?
- How often does `scripts/verify` pass at the first try?
- Which guard rule stops the agents most often?

## Read the report

In a repo with jt-forge:

```bash
scripts/usage-report
scripts/usage-report --days 7
scripts/usage-report --json
```

On a machine with the machine layer, for any repo:

```bash
~/.harness/bin/usage-report --repo /path/to/repo
```

In the jt-forge clone, the script is `core/bin/usage-report`.

This is an example. The numbers are not from a real project:

```
jt-forge usage, all records

AGENT        SESSIONS  TURNS          INPUT       OUTPUT      CACHE READ   CACHE WRITE  UNKNOWN
antigravity         2      4         12,256       46,743       7,987,015             -        0
claude              8     30         40,784      234,646      20,900,675     1,825,599        0
grok                2     11              -            -               -             -        2
total              12     45         53,040      281,389      28,887,690     1,825,599        2
Token counts are best effort. UNKNOWN: sessions without a token count.

Turns per session:            3.8
Verify runs that passed:      71% (40 of 56)
First verify passed:          58% of 12 session(s) with a verify run
Follow-ups per turn:          0.6 (commit 12, verify 16)
Denied by a guard:            9 (recursive-rm 4, secret-read 3, push-to-main 2)
Asked by a guard:             7 (push 5, rm 2)
Work-in-progress commits:     1
```

| Line | Meaning |
|---|---|
| SESSIONS | Sessions with a start or a turn in the log. |
| TURNS | Prompts of the user that the agent finished. Work after a follow-up of the stop hook is a part of the same turn. |
| INPUT, OUTPUT, CACHE READ, CACHE WRITE | Tokens, as the agent program writes them in its transcript. `-` means that no number is known. |
| UNKNOWN | Sessions without a token count. |
| Verify runs that passed | Runs of `scripts/verify` by the stop hook. Your own runs do not count. |
| First verify passed | The share of sessions in which the first verify run passed. |
| Follow-ups per turn | How often the stop hook sent the agent back to work: `verify`, `commit`, `remember`, or `compound`. |
| Denied, Asked | Answers of the guards. The report shows the five most frequent rules. |
| Work-in-progress commits | Commits that `pre-compact-wip` made. |

`--days N` selects the sessions with a record in the last N days. Each selected session counts in full.

## What the log contains

Each line has the time, the agent, the session ID, the kind of record, and a value.

| Kind | Written by | Value |
|---|---|---|
| `start` | `session-start` | `-` |
| `turn` | `stop-verify`, at each stop | the number of follow-ups before this stop. `0` is a new turn. |
| `verify` | `stop-verify`, at each stop | `pass`, `fail`, or `none` (verify did not run) |
| `followup` | `stop-verify` | `verify`, `commit`, `remember`, or `compound` |
| `tokens` | `stop-verify` | the totals of the session so far: input, output, cache read, cache write. Then the model. |
| `transcript` | `stop-verify` | the path of a transcript that is too large for a hook. See below. |
| `deny`, `ask` | the guards, and `tdd-guard` for `deny` | a short name of the rule, for example `force-push` |
| `wip` | `pre-compact-wip` | `commit` |

The log does **not** contain commands, prompts, file names, or file content. There is one path: the kind `transcript` holds the path of the transcript. The report never shows this path, and it never shows a session ID.

## Where the log is

- In a repo: `jt-forge-usage.tsv` in the git folder, usually `.git/`. Git never commits it. All worktrees of the repo share one log.
- Outside a repo: `~/.harness/state/usage.tsv`.

The log stays on your machine. jt-forge sends it nowhere. The log has 5000 lines at most. When it is full, the oldest 1000 lines go. You can delete the file at any time.

When the machine layer and the repo layer are both installed, only one copy of a hook writes. So no record counts twice.

## Token counts are best effort

The hook input has no token counts. So the stop hook reads the transcript of the session. The formats of the transcripts are not documented, and they can change with each version of an agent program.

| Agent | Token counts |
|---|---|
| Claude Code | Yes, from the transcript. |
| Antigravity | Yes, from the transcript. The format has no number for cache write. |
| Grok Build | No. The format is not known to us. |
| Gemini CLI | No. The format is not known to us. |

- If a field is missing, the hook records no count. It does not guess. The report then counts the session as UNKNOWN.
- A count can be too low. For example, the tokens of a subagent can be in a different file. The hook does not read that file. Also, Claude Code can write the last messages after the hook ran ([hooks](https://code.claude.com/docs/en/hooks)). The next stop then counts them.
- A count can be too high. For example, an agent program can copy old messages into the transcript of a new session.
- The agent programs can define "input" in different ways. Do not compare two agents by this number alone.
- The hook reads a transcript of at most 8 MB, for two seconds at most. For a larger one, it records the path, and the report counts the tokens later.
- Do not use these numbers to check a bill.

Claude Code has a documented source for token numbers: its OpenTelemetry export. Use it when you need exact numbers. Set `CLAUDE_CODE_ENABLE_TELEMETRY=1` and an exporter for the metrics. The metric is `claude_code.token.usage`. See [Monitoring usage](https://code.claude.com/docs/en/monitoring-usage).

## Turn it off

Set this key in `.harness/harness.env`:

```
USAGE_LOG=0
```

The hooks then write no records in this repo. The old log stays until you delete it. A folder without `harness.env` uses the default, which is on.
