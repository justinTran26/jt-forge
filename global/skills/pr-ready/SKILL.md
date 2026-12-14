---
name: pr-ready
description: Use when work is done and the user wants a pull request. Prepares the branch and the PR text. Does not merge.
---

1. Confirm that you are on a branch, not main.
2. Confirm that verify passed. Confirm that no secret is in the diff.
3. Confirm the commit author. Run `git log -1 --format='%an <%ae>'`. It must match the repo owner in `.cursor/owner.env`.
4. Write the PR text: What changed. Why. How you tested. Sources. Risks.
5. Ask the user before you push or open the pull request. Never merge.
