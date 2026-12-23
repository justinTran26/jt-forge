---
name: plan-review
description: Use when the user asks for a plan review, or before a change that touches more than about 5 files. Gets a second, fresh review of the plan before any code is written.
---

A reviewer with a clean context finds gaps that the author cannot see.

1. Write the plan as numbered steps. Each step names the files and has a check. Add the task text and the assumptions.
2. Start the `plan-reviewer` subagent. Give it the plan, the task, and the paths of the key files. It starts with no memory of this chat, so include all it needs.
3. For a different model: the user can set `model:` in the file of the `plan-reviewer` subagent to a model ID. Or the user can open a new chat with another model and paste the plan with the prompt from that file.
4. Show the review to the user. Then update the plan. Mark each review point as fixed, rejected (with the reason), or open.
5. Do not write code until the user approves the plan.

Sources: subagents (clean context, `model`): https://code.claude.com/docs/en/sub-agents, https://antigravity.google/docs/subagents, https://geminicli.com/docs/core/subagents/, https://docs.grok.com/build/agents-window/subagents
Idea: a second review of the plan before code, https://maxghenis.com/blog/my-claude-code-config/
