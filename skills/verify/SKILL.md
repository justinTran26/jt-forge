---
name: verify
description: Use before you say that work is done. Runs the repo checks and shows the real result as proof.
---

1. Run `./scripts/verify`.
2. If it fails, fix the cause. Do not weaken a test or a rule to make it pass.
3. Show proof: the command, the exit code, and the real last lines of output. For a UI or API change, also run it once and show what you saw. A claim without output is not proof.
