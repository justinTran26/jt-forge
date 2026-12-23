---
name: handoff
description: Use when the user asks for a handoff, a context reset, or a note for the next agent session. Writes a short, factual state file.
---

Write `.harness/handoff.local.md`. Do not commit it. If `.gitignore` has no line for `.harness/*.local.md`, ask the user before you add it.
The next session starts with no memory. The session-start hook tells it to read this file.

1. Run `git status --short`, `git branch --show-current`, and `git log --oneline -5`.
2. Write these sections. Keep each one short:
   - **Goal:** what the user asked for.
   - **State:** done, in progress, not started. Commit hashes for done work.
   - **Checks:** the verify command and its real result. Name what is failing or skipped.
   - **Decisions:** what was chosen and why. What was ruled out.
   - **Next:** ordered steps. Each step has a done-test.
   - **Open questions:** what needs the user.
3. Mark each fact as verified (you ran it), inferred, or unknown.
4. Put no secret, token, or personal data in the file.
5. Do not push. Do not stage other work.
