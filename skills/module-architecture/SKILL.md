---
name: module-architecture
description: Use when you add a module, service, endpoint, or folder, or change the folder structure. Rules for layers, boundaries, and abstractions.
---

Load when: you add a module, service, endpoint, or folder, or change the folder structure.

Tags: [SENSOR: check] means a tool checks the rule. [GUIDE] means only this text does.

1. Imports go down the layers only. UI -> hooks -> services -> data. Routers -> services -> repositories. [SENSOR: dependency-cruiser (`scripts/verify.d/11-expo-layers.sh`), import-linter (`21-fastapi-layers.sh`)]
2. Domain and service code never imports UI, the HTTP framework, or ORM query builders. [SENSOR: the layer checks above, for the layers they know] Other cases: [GUIDE]
3. Parse untrusted input at the edge (request bodies, webhooks, env vars, third-party replies) into typed values: Zod, Pydantic. Inner code takes typed values and does not parse again. [GUIDE]
4. Pass clocks, random sources, storage, and HTTP clients in as parameters. Do not call `new Date()` or a global client inside business logic. [GUIDE]
5. No factory, plugin system, or wrapper for code used once. Copy twice. Make the abstraction on the third real use. [GUIDE]
6. Write decisions and long plans in `docs/` in the repo, not only in chat. [GUIDE]
7. When a layer check fails, read its message. It names the rule. Move the code to the right layer. Do not change the check. [GUIDE]

Sources: Alexis King, "Parse, don't validate", https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/. dependency-cruiser, https://github.com/sverweij/dependency-cruiser. import-linter, https://import-linter.readthedocs.io/.
