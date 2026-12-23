<!-- This PR may be public. No secrets, prompt text, local paths, or personal details. -->
## Why
The problem or the task, and the reason for this change. Link the issue if there is one.

## What changed
- Each change, one line. Keep refactors and behavior changes apart.

## Verification proof
Exact commands and their real output (exit 0). Screenshots for UI changes.

```
./tests/run-all.sh
```

Fresh-context review (pr-ready skill): ready / not ready, with the counts.

## Risk and rollback
- What can break, and who sees it.
- How to undo it (for example: revert this PR). Data or schema steps, if any.

## Checklist
- [ ] Branch, not main. Commit messages are Conventional Commits.
- [ ] All commits use the owner identity in `.harness/owner.env` (`./template/scripts/check-author.sh`).
- [ ] No secrets, keys, or .env files in the diff.
- [ ] `./tests/run-all.sh` and `scripts/build.sh --check` passed locally.
- [ ] Sources for new APIs or rules are linked.
- [ ] AI help is noted, if used.
