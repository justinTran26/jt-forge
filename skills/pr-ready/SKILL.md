---
name: pr-ready
description: Use when work is done and the user wants a pull request. Runs a fresh-context review, then prepares the branch and the PR text. Does not merge.
---

1. Confirm that you are on a branch, not main.
2. Run `./scripts/verify`. It must pass. Keep the output for step 6.
3. Review gate: start the `diff-reviewer` subagent. Give it the task text and the range `main...HEAD`. Give it no other context.
   - Any CRITICAL finding stops the PR. Fix it, commit, and run step 2 and step 3 again.
   - Fix each MAJOR finding, or write in the PR text why you did not.
   - If subagents are not available, run the `review-diff` skill in a new chat. The same gate applies.
4. Confirm that no secret is in the diff, and that each commit message is a Conventional Commit.
5. Confirm the commit author: `git log -1 --format='%an <%ae>'`. It must match `.harness/owner.env`.
6. Write the PR text with the sections of `.github/pull_request_template.md`:
   Why. What changed. Verification proof (the commands and their real output). Risk and rollback. Add the review result line.
7. Ask the user before you push or open the pull request. Never merge.
