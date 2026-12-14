---
name: pr-ready
description: Use when work is done and the user wants a pull request. Prepares the branch and the PR text. Does not merge.
---

1. Confirm that you are on a branch, not main.
2. Run the `review-diff` skill. Fix real problems first.
3. Confirm that verify passed and that no secret is in the diff.
4. Confirm the commit author: `git log -1 --format='%an <%ae>'`. It must match `.cursor/owner.env`.
5. Write the PR text: What changed. Why. How you tested (paste the verify output). Sources. Risks.
6. Ask the user before you push or open the pull request. Never merge.
