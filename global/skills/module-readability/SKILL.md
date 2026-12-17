---
name: module-readability
description: Use when you write or refactor application code. Rules for size, control flow, errors, names, and comments.
---

Load when: you write or refactor application code. The always-on rule `10-coding-principles.mdc` has the core rules (simple code, surgical changes). This module adds detail.

Tags: [SENSOR: check] means a tool checks the rule. [GUIDE] means only this text does.

1. Keep functions at 70 lines or less, complexity 10 or less, files at 400 lines or less. [SENSOR: Expo size check (ESLint `max-lines-per-function`, `complexity`, `max-lines`); FastAPI size check (ruff `C901`, `PLR0915` statement count, `file-length.sh`)]
2. Keep the main path flat. Use early returns. Max nesting depth 3. [SENSOR: ESLint `max-depth`] Python: [GUIDE]
3. Never swallow an error. No empty catch, no bare except, no `except: pass`. Handle it, or add context and raise again. [SENSOR: ESLint `no-empty`; ruff `E722`, `S110`]
4. Use full words in names (`connection`, not `conn`). Put the unit last (`timeout_ms`). Avoid boolean flag parameters. [GUIDE]
5. Comments say why, not what. Write down invariants, edge cases, and workarounds. [GUIDE]
6. Let the formatter format. Do not reformat code that your task does not touch. [SENSOR: `quality-on-edit.sh` runs the formatter of the repo after each edit]

The size checks warn by default. `SIZE_STRICT=1` in `.cursor/harness.env` makes them fail.

Sources: ESLint rules, https://eslint.org/docs/latest/rules/. Ruff rules, https://docs.astral.sh/ruff/rules/. TigerStyle (70-line limit), https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md.
