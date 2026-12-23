# Upgrading from 0.5 to 1.0

Version 0.5 supported one agent and kept all its files in `.cursor/`. Version 1.0 supports four agents. Shared files moved to `.harness/`.

You can upgrade in steps. A 0.5 repo keeps working with a 1.0 machine install: the hooks read `.harness/` first and the old `.cursor/` files second. Script names and flags from 0.5 still work. One flag changed: `apply.sh --force` now means `--update`. It no longer replaces files that the repo owns.

## What moved

In your repos:

| 0.5 | 1.0 |
|---|---|
| `.cursor/hooks/*.sh` | `.harness/hooks/**` |
| `.cursor/harness.env` | `.harness/harness.env` |
| `.cursor/owner.env` | `.harness/owner.env` |
| `.cursor/.harness-version` | `.harness/lock` |
| `.cursor/handoff.local.md` | `.harness/handoff.local.md` |
| `.cursor/hooks.json`, `.cursor/rules/`, `.cursor/agents/` | same place, for Grok Build |

On your machine:

| 0.5 | 1.0 |
|---|---|
| `~/.cursor/hooks/` | `~/.harness/hooks/` |
| `~/.cursor/.jt-forge/` | `~/.harness/state/` |

In the jt-forge repo:

| 0.5 | 1.0 |
|---|---|
| `global/hooks/` | `core/hooks/` |
| `global/hooks/_lib.sh` | `core/hooks/lib/common.sh` |
| `global/bin/trash` | `core/bin/trash` |
| `global/agents/` | `core/agents/` |
| `global/user-rules.md` | `core/rules/user-rules.md` |
| `global/skills/` | `skills/` |
| `global/*.json`, `global/global-ignore.txt` | `adapters/grok/` |
| `template/.cursor/rules/*.mdc` | `template/rules/*.md` |
| `template/.cursor/harness.env` | `core/policy/harness.env` |
| `template/.cursor/*.json`, `template/cursorignore.template` | `adapters/grok/` |

## 1. Update the clone

In your jt-forge clone, on `main`:

```bash
git pull --ff-only
```

## 2. Upgrade the machine layer

```bash
scripts/install-global.sh --dry-run
scripts/install-global.sh
```

The script finds the 0.5 install. It backs up and removes the old files, keeps the old backups, and deletes the old manifest. It installs each agent that it finds in `~/.claude`, `~/.gemini`, and `~/.cursor`. Antigravity and Gemini CLI share `~/.gemini`. The [Antigravity page](agents/antigravity.md#machine-layer) shows how the script tells them apart. To pick one agent, add `--agent grok`.

For Grok Build, paste `core/rules/user-rules.md` into the user rules again if your copy is old.

## 3. Upgrade each repo

1. Create a branch in the repo, for example `chore/jt-forge-1.0`. Commit or stash other work first.
2. Look at the dry run. **Name your stacks and agents again:** a 0.5 repo has no `.harness/lock`, so the script cannot know them. Without `--agent`, you get Claude Code, Antigravity, and Grok Build. To get Gemini CLI (legacy), add `--agent gemini`.

   ```bash
   scripts/apply.sh --agent claude --agent grok --stack expo-rn --update --dry-run /path/to/repo
   ```

3. Run the same command without `--dry-run`.

   ```bash
   scripts/apply.sh --agent claude --agent grok --stack expo-rn --update /path/to/repo
   ```

   `.harness/harness.env` and `.harness/owner.env` start from your old files. New policy keys are added. Managed files are replaced.

4. Read each `SKIP` line. These are files that the repo owns, such as `AGENTS.md`, `.github/**`, and the stack checks in `scripts/verify.d/`. The script does not change them. Copy what you want from the diff by hand.

## 4. Remove the old files

First find text that still names the old paths:

```bash
cd /path/to/repo
grep -rnE '\.cursor/(hooks/|harness\.env|owner\.env|\.harness-version|handoff)' AGENTS.md .github scripts
```

Change each hit to the new path. This matters: the 0.5 size checks in `scripts/verify.d/` read `SIZE_STRICT` from `.cursor/harness.env`. If you delete that file first, they go back to warnings.

Then delete the old files. `apply.sh` lists them at the end of its run and never deletes them itself:

- `.cursor/hooks/`
- `.cursor/harness.env`
- `.cursor/owner.env`
- `.cursor/.harness-version`

Move `.cursor/handoff.local.md` to `.harness/handoff.local.md` if you have one. In `.gitignore`, use the pattern `.harness/*.local.md`.

Keep the rest of `.cursor/` if you use Grok Build.

## 5. Check and commit

```bash
scripts/harness-check.sh /path/to/repo
```

Run this in the jt-forge clone. Fix each `MISSING` and `OUTDATED` line. Then review the diff, commit, and open a pull request. Do the first-session checklist of your agent: [Claude Code](agents/claude-code.md#confirm-that-it-works), [Antigravity](agents/antigravity.md#confirm-that-it-works), [Gemini CLI](agents/gemini-cli.md#confirm-that-it-works), [Grok Build](agents/grok-build.md#confirm-that-it-works).

## What changed in behavior

- The guards allow, ask, and deny the same commands as in 0.5.
- A guard without `jq` now blocks by itself, with a message. In 0.5 it gave no answer and relied on the `failClosed` setting of the agent.
- With both layers installed, side hooks run once. In 0.5 they ran twice.
- `check-author.sh` reads `owner.env` as data. In 0.5 it executed the file.
- Your settings files for Claude Code, Antigravity, and Gemini CLI are merged, not replaced.

## Go back

On the machine, `scripts/install-global.sh --uninstall` removes 1.0. Then check out the old version of jt-forge and run its `install-global.sh`. In a repo, revert the pull request.
