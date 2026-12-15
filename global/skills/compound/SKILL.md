---
name: compound
description: Use after a task, when the stop hook asks for it, or when the user says "compound". Turns repeated mistakes of this session into proposed rule, skill, or test changes. Proposes only. Never edits rules on its own.
---

Goal: each mistake happens at most twice. Then a check, a rule, or a test stops it.

1. List the mistakes of this session. Use facts only: hook blocks and quality errors (the stop hook lists them), failed verify runs, user corrections, and wrong assumptions. For each, write one line: what happened and why.
2. Ratchet: propose a change only for a mistake that happened twice (the stop hook marks it "repeat"), or for a rule that the user stated. For a first mistake, write one line "first time: <mistake>" and propose nothing.
3. For each mistake that passes step 2, pick the strongest fix that is small:
   - a test or a check in `scripts/verify.d/`, or a lint rule (strongest)
   - a hook or guard rule in jt-forge (for problems in many repos)
   - one line in a topic module skill (`module-*`)
   - one line in `AGENTS.md` or a `.cursor/rules/*.mdc` file (weakest; costs context in each session)
   Skip mistakes that a rule cannot stop. Say so.
4. One in, one out: for each line that you add to AGENTS.md or a rule file, remove, merge, or move one old line. Run `scripts/rule-budget.sh`.
5. Show all proposals as one unified diff in the chat. Under it, give one line per change: the mistake it stops.
6. Do not write the files. Do not commit. Wait for the user. Apply only the parts the user approves.
   For a change to jt-forge (rules, skills, hooks), open a PR with `scripts/propose-rule.sh` (`--rule` or `--patch`), as in the `remember` skill. Show the PR text first.
7. If there were no repeated mistakes, say "No changes proposed." and stop.

Ideas: the "compound" step (Dan Shipper), listed at https://prehistoriq.com/stacks/tricks.md. Fix each agent mistake in the harness (Mitchell Hashimoto, "Engineer the Harness"), https://mitchellh.com/writing/my-ai-adoption-journey.
