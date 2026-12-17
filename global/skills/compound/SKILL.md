---
name: compound
description: Use after a task, when the stop hook asks for it, or when the user says "compound". Turns the mistakes of this session into proposed rule, skill, or test changes. Proposes only. Never edits rules on its own.
---

Goal: each mistake happens once. The next session gets a rule, a check, or a test that stops it.

1. List the mistakes of this session. Use facts only: hook blocks and quality errors (the stop hook lists them), failed verify runs, user corrections, and wrong assumptions. For each, write one line: what happened and why.
2. For each mistake, pick the strongest fix that is small:
   - a test or a check in `scripts/verify.d/` (strongest)
   - a hook or guard rule in jt-forge (for problems in many repos)
   - one line in `AGENTS.md` or a `.cursor/rules/*.mdc` file
   - a step in a skill
   Skip mistakes that a rule cannot stop. Say so.
3. Keep rules short. Change an old line before you add a new one. Remove a rule that no longer helps.
4. Show all proposals as one unified diff in the chat. Under it, give one line per change: the mistake it stops.
5. Do not write the files. Do not commit. Wait for the user. Apply only the parts the user approves.
   For a change to jt-forge (rules, skills, hooks), open a PR with `scripts/propose-rule.sh` (`--rule` or `--patch`), as in the `remember` skill. Show the PR text first.
6. If there were no real mistakes, say "No changes proposed." and stop.

Idea: the "compound" step (Dan Shipper), listed at https://prehistoriq.com/stacks/tricks.md.
