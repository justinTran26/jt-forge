---
name: module-typing
description: Use when you define data models, API contracts, state machines, or money or safety logic. Rules for types and invariants.
---

Load when: you define data models, API contracts, state machines, or money or safety logic.

Tags: [SENSOR: check] means a tool checks the rule. [GUIDE] means only this text does.

1. No escape hatches: no `any`, no non-null assertion (`!`), no `@ts-ignore` or bare `# type: ignore`. Fix the type at its source, or write a type guard. [SENSOR: Expo size check (typescript-eslint `no-explicit-any`, `no-non-null-assertion`, `ban-ts-comment`, when the ESLint config loads typescript-eslint); FastAPI size check (ruff `ANN401`, `PGH003`)]
2. No unsafe `as` casts. [GUIDE] (The lint rule for this needs type information. The size check does not load it.)
3. Make bad states impossible. Use a union with a status field, not many booleans. End each switch with an exhaustive `never` check. [GUIDE]
4. Money is integer minor units (cents) or a decimal type. Never a float. [GUIDE]
5. Give IDs of different kinds different types (`UserId`, `OrderId`). [GUIDE]
6. A function with 2 or more parameters of the same primitive type takes one options object. [GUIDE]
7. Check preconditions and postconditions on critical state changes. [GUIDE]
8. Use the strictest compiler settings the project allows (`strict` in tsconfig). [SENSOR: `quality-on-edit.sh` runs the typecheck when `QUALITY_TYPECHECK=1`]

Sources: typescript-eslint rules, https://typescript-eslint.io/rules/no-explicit-any/. Ruff rules ANN401 and PGH003, https://docs.astral.sh/ruff/rules/any-type/ and https://docs.astral.sh/ruff/rules/blanket-type-ignore/. Power of 10 rule 5 (assertions), https://spinroot.com/gerard/pdf/P10.pdf.
