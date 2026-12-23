# Security policy

## Report a problem

Report a security problem in private. Use GitHub "Report a vulnerability" in the Security tab of this repo. Do not open a public issue for a security problem.

A bypass of a guard is a security problem when a normal agent could hit it by accident. Give the agent, the command, and the decision that you expected.

## What jt-forge protects against

jt-forge lowers the risk of agent **mistakes**: a push to main, a force push, a recursive delete, a read of a secret file, a commit under the wrong name, or work that is "done" but not tested.

## What it does not protect against

- **A hostile model or hostile repo content.** The guards read the text of a command. A command can be written so that the text looks harmless.
- **Scripts.** The guards see the command that starts a script. They do not see what the script does.
- **A change to the harness itself.** An agent that can edit files can edit `.harness/` and the settings files. Review changes to these files in each pull request. The template `CODEOWNERS` file lists them for this reason.
- **A repo that you do not trust.** Hooks in a repo are programs that run on your machine. Read them before you open the repo with an agent.

The hard limits are outside the agent: a sandbox, tokens with few rights, GitHub branch protection, and your review.

## Design choices

- A guard that cannot run blocks the command.
- Policy and identity files are read as data. They are never executed.
- The repo holds no token. The MCP examples read the token from an environment variable, and the GitHub server runs in read-only mode.
- The installers keep a backup and undo only what they added.
- Third-party GitHub Actions are pinned to a commit.

Known limits for each agent: [docs/SPEC.md](docs/SPEC.md#12-known-limits).
