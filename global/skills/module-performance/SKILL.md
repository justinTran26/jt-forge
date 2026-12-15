---
name: module-performance
description: Use when you write algorithms, database queries, batch jobs, caches, or hot paths. Rules for data structures, I/O, and bounds.
---

Load when: you write algorithms, database queries, batch jobs, caches, or hot paths.

Tags: [SENSOR: check] means a tool checks the rule. [GUIDE] means only this text does.

1. Save cost in this order: network, disk, memory, CPU. Do not add a network call to save CPU. [GUIDE]
2. No lookups in a loop on a big list (`includes`, `indexOf`, `find`, `in list`). Build a Map or Set once. [GUIDE]
3. No await, query, RPC, or file read inside a loop (N+1). Batch the call (`WHERE id IN (...)`, bulk APIs). [SENSOR: ESLint `no-await-in-loop` in the Expo size check] Python: [GUIDE]
4. Give each retry loop, page crawl, queue, cache, and buffer a maximum. Use capped iteration, not unbounded recursion. [GUIDE]
5. Keep config parsing, validation, and allocation out of tight loops. [GUIDE]
6. Stream big files and payloads. Do not load them all into memory. [GUIDE]
7. For an endpoint that reads a list, add a test that counts the queries. The count must not grow with the data. [GUIDE: write this test]

Measure before you optimize. Put the number in the PR text.

Sources: NASA/JPL "Power of 10" rule 2 (fixed loop bounds), https://spinroot.com/gerard/pdf/P10.pdf. TigerStyle, https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md. ESLint no-await-in-loop, https://eslint.org/docs/latest/rules/no-await-in-loop.
