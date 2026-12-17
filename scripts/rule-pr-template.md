<!-- PR text for scripts/propose-rule.sh. Keep every heading. This PR is public:
     no prompt text, no local paths, no emails, no personal details. Write the rule in general terms. -->
## Why
### Rule
One line. Imperative. Example: "Use named exports, not default exports."

### Scope
global, template, stack:expo-rn, or stack:fastapi. One line on why this scope.
Trigger: the same mistake happened twice (say what), or the owner stated the rule.

## What changed
- The rule line that this PR adds, and the target file.

### Conflicts
- Rules that this rule duplicates or contradicts (file and line text).
- One in, one out: rules that this PR removes or merges to keep the file short.

## Verification proof
### Research
- What the official docs say. Quote one short line. Source URL.
- Max 3 sources. Official docs first.

### Criticism
- Known problems or cases where the rule is wrong. Source URL for each.
- Write "None found" if you found none. Say what you searched.

Paste the output of `scripts/rule-budget.sh`.

## Risk and rollback
Recommendation: merge, change, or do not merge. One or two sentences with the reason.
Rollback: revert this PR, then run `scripts/sync-global.sh`.
