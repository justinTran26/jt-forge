---
name: review-diff
description: Use before you open a pull request, or when the user asks for a review. Reviews the diff with fresh eyes and tries to prove each change wrong. Reports only real problems.
---

Run this review with no memory of the work: use the `diff-reviewer` subagent, or a new chat. A different model finds different problems.

1. Read the diff: `git diff main...HEAD` (or the range the user gives). Read the task or PR text.
2. For each changed file, try to prove the change wrong. Ask:
   - Does it do what the task says, and nothing else?
   - Which input or state breaks it? Is there a test for that case?
   - Does it touch security, data, or money?
   - Does it break a hard invariant in AGENTS.md?
   - Does it add a dependency, a secret, or a file that does not belong?
3. Run `./scripts/verify`. Do not trust a claim that you did not check.
4. Report only real problems. For each: severity (CRITICAL, MAJOR, MINOR), file and line, what breaks, and proof (a command, a test, or a quote). If you cannot prove it, do not report it. Do not pad the list.
5. End with one line: "ready", or "not ready: <n> critical, <n> major, <n> minor".
