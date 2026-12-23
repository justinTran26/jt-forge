---
alwaysApply: true
---

- State your assumptions before you code. If the task has two meanings, ask. If a simpler way exists, say so.
- Write the simplest code that works. No feature, option, or abstraction that the task does not ask for. No helper or layer for code that is used once. No error handling for cases that cannot happen. If 200 lines can be 50, rewrite it.
- Make surgical changes. Each changed line must trace to the task. Do not reformat, rename, or refactor nearby code. Match the style of the file. Mention unrelated problems. Do not fix them.
- Remove only the imports, variables, and functions that your change made unused.
- Turn the task into a check first: a failing test for a bug or a feature. For more than one step, write each step with its check. Never change a test only to make it pass.
- Read a file before you change it. Check the docs for each API, flag, and version.
