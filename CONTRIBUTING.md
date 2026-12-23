# Contributing

Thank you for your help. Read [docs/architecture.md](docs/architecture.md) first. [docs/SPEC.md](docs/SPEC.md) is the exact contract. If the code and the specification disagree, one of them has a bug.

## Set up

You need `bash`, `git`, and `jq`. For lint and the secret scan, you also need `shellcheck` and `gitleaks`. `pre-commit` runs both for you:

```bash
pre-commit install
```

## Check your change

```bash
./tests/run-all.sh
shellcheck scripts/*.sh scripts/lib/*.sh core/hooks/run core/hooks/*.sh core/hooks/lib/*.sh core/bin/trash core/bin/usage-report template/scripts/* tests/*.sh tests/live/*.sh tests/live/agents/*.sh
find . -name '*.json' -not -path './.git/*' -print0 | xargs -0 -n1 jq empty
scripts/build.sh --check
gitleaks git .
```

`scripts/build.sh` writes the generated files in `adapters/claude/plugin/`. If `--check` fails, run `scripts/build.sh` and commit the result. Never edit a generated file by hand.

Some tests need real tools and print `SKIP` without them. To run them, give a folder that contains `node_modules`:

```bash
NODE_TOOLS=/path/to/tools tests/test-stack-tools.sh
COMMITLINT_TOOLS=/path/to/tools tests/test-playbook.sh
```

Write portable shell: bash 3.2 (macOS) and bash 5 (Linux). Do not use `mapfile`, `sed -i`, or flags that only GNU tools have.

Write docs and messages for people in ASD-STE100 Simplified Technical English: short sentences, active voice, and one instruction for each sentence. This rule is not for code, commands, or quoted output.

## Branches, commits, and pull requests

- Work on a branch. Never commit or push to main.
- Write Conventional Commits: `type(scope): subject`. CI checks them with commitlint.
- Commit as yourself. Add no tool bylines and no Co-authored-by lines for tools.
- `check-author.sh` warns when a commit is not by the repo owner. On a pull request from another person, this warning is expected.
- Fill in each heading of the pull request template: Why, What changed, Verification proof, Risk and rollback.
- This repo is public. Add no token, key, personal detail, or licensed asset.
- An agent must ask its user before it pushes or opens a pull request. It never merges.
- Ask first, in an issue, before you change a guard rule, a permission, or the network allow list.

## Mirror, do not extend

An adapter copies the policy of the core into the native settings of one agent: allowed commands, secret files, network list. It adds nothing of its own. A new policy entry is a separate pull request. It changes the core and all adapters together. So a reviewer can trust that an adapter change does not change what an agent may do.

## Add a rule

Rules go through the [rule loop](docs/rule-loop.md). Use `scripts/propose-rule.sh`. Keep rule files short: one in, one out.

## Add a hook

1. Write `core/hooks/<hook>.sh`. Source `lib/common.sh` and call `hook_begin guard` or `hook_begin side` first. Read only the `HOOK_*` variables. Answer only with the `emit_*` functions. Name no agent.
2. Add the name to the fixed list in `core/hooks/run`.
3. Add the wiring to `hooks.json` in each folder of `adapters/`. Use the same time limit: seconds for claude, antigravity, and grok, milliseconds for gemini.
4. Add a policy key to `core/policy/harness.env` if the user must be able to turn the hook off.
5. Run `scripts/build.sh`, so the plugin gets the new wiring.
6. Add tests for each agent. Update the hook list in `tests/test-adapters.sh`.
7. Describe the hook in `docs/hooks.md` and in the tables of `docs/SPEC.md`.

## Add an agent

1. Read the hook documentation of the agent. Write down the events, the input, the output, and what exit code 2 does. Find out if a hook that fails blocks the call or lets it through. Link the source of each fact.
2. Write `core/hooks/lib/agent-<id>.sh`: `agent_parse`, the native output of each `emit_*` function, `AGENT_CAN_INJECT_PROMPT`, `AGENT_REPO_WIRING`, and `AGENT_HOME_WIRING`. If you know the format of the transcript, also write `agent_usage_filter` for the [usage log](docs/usage.md).
3. Add the id to the fixed list in `core/hooks/run`, and to `KNOWN_AGENTS` in `scripts/lib/render.sh`. If exit code 2 does not block on this agent, write `agent_fail_closed` in the file of step 2, and add its guards to the two `case` blocks in `run`. Both print a "deny" answer.
4. Make `adapters/<id>/` with `hooks.json`, `agent.frontmatter`, and the native settings. Data only, no logic.
5. Teach `scripts/lib/render.sh`, `scripts/lib/stage.sh`, and `scripts/lib/merge.sh` where the files go and how they look.
6. Add a column for the agent to the tests. The case table of `tests/test-guard.sh` must give the same decision on each agent.
7. Write `docs/agents/<product-name>.md`, for example `claude-code.md`. Do not name the file `<id>.md`: on a file system that ignores case, an agent loads `claude.md` or `gemini.md` as an instruction file. Say plainly what is not covered.
