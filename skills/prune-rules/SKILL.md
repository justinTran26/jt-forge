---
name: prune-rules
description: Use when the user asks to prune or audit the rules, or after a major model upgrade. Sorts each rule into delete or keep and opens one PR. Proposes only.
disable-model-invocation: true
---

Goal: fewer, better rules. Rules that a model follows by default only cost context.

1. Collect the rules: `core/rules/user-rules.md`, `template/AGENTS.md`, `template/rules/*.md`, `stacks/*/rules/*.md`, and the `skills/module-*` skills.
2. Put each rule in one bucket:
   - Model patch: general advice that a current model follows without the rule. Action: delete.
   - Environment fact: a tool, command, path, or quirk of this setup that a model cannot guess. Action: keep.
   - House decision or hard invariant: a choice for this project (identity, branches, layers, money type). Action: keep.
   If you are not sure, keep the rule and mark it "unsure".
3. For each rule that a tool checks ([SENSOR]), keep the check. Delete the text only if the check message tells the agent how to fix the problem.
4. Move rules that only some tasks need from AGENTS.md or a rule file into a `module-*` skill.
5. Show a table: rule, bucket, action, reason. Then show one unified diff.
6. Copy `scripts/rule-pr-template.md`, fill every required heading (Why, What changed, Verification proof with Research and Criticism, Risk and rollback), and run `scripts/rule-budget.sh` into `## Verification proof`.
7. Wait for the user. Show the PR text first, then open the approved part with `scripts/propose-rule.sh --patch FILE --title "docs(rules): prune after model upgrade" --body-file <file>`. Never edit rule files in place.

Background: context files with needless rules raise cost and do not raise success (Gloaguen et al., ETH Zurich SRI Lab, 2026), https://www.sri.inf.ethz.ch/publications/gloaguen2026agentsmd.
