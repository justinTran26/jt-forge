# Credits

jt-forge Phase 2 takes ideas from public setups. All code and text here is written new for jt-forge. No file is copied. Where an idea came from a repo with a license, the license is shown. Where a repo has no license, only the general idea is used.

| Idea | Source | What changed in jt-forge | License of source |
|---|---|---|---|
| Move files to a dated trash folder, not rm | https://github.com/n8watkins/dotfiles (bin/trash) | New `global/bin/trash`. Works on macOS and Linux. Falls back to a temp folder in a sandbox. Has its own tests. | MIT |
| Block rm -r. Say what to use instead | https://github.com/n8watkins/dotfiles (hooks) | The guard allows rm -r only for rebuildable folders (node_modules, dist, build). Other targets get "use trash". | MIT |
| Force one package manager per repo | https://github.com/n8watkins/dotfiles and https://maxghenis.com/blog/my-claude-code-config/ | Policy keys in `.cursor/harness.env`. The guard hook enforces them. The stack sets the key. | MIT (dotfiles) |
| Save work in progress before the context is compacted | https://maxghenis.com/blog/my-claude-code-config/ | `pre-compact-wip.sh` on the Cursor `preCompact` event. It only commits locally, on a branch, as the repo owner. | Blog post (idea only) |
| Ask the agent to commit when it stops with changes | https://maxghenis.com/blog/my-claude-code-config/ | The stop hook sends one follow-up message after verify passes. It never pushes. | Blog post (idea only) |
| Hooks are hard limits. Prompts are soft limits | https://prehistoriq.com/stacks/tricks.md (repo: https://github.com/prehistoriq/stacks) | Kept as the base design. The README table lists the hard limit for each rule. | Idea only |
| Turn each agent mistake into a rule or a script | https://prehistoriq.com/stacks/tricks.md (repo: https://github.com/prehistoriq/stacks) | One rule per past mistake. The tests prove each rule. | Idea only |
| Write a failing test first. Review with fresh eyes | https://prehistoriq.com/stacks/tricks.md (repo: https://github.com/prehistoriq/stacks) | `10-coding-principles.mdc` and the `review-diff` skill. | Idea only |
| Make a plan before a big task. Watch agent count | https://prehistoriq.com/stacks/tricks.md (repo: https://github.com/prehistoriq/stacks) | One line each in user rules. | Idea only |
| Think first. Keep it simple. Change only what is needed. Define success first | https://github.com/multica-ai/andrej-karpathy-skills | New short rule file `10-coding-principles.mdc`. Written again in my own words. | No license (idea only) |
| Block destructive commands. Explain the safe option | https://github.com/Dicklesworthstone/destructive_command_guard | Idea only. No code or patterns copied. The license has extra terms for AI companies. The jt-forge guard has its own small rule set. | MIT with extra terms |
| Skill format and ideas: review, handoff, verify, release checks | https://github.com/Abdalkaderdev/awesome-coding-agent-skills | New skills `review-diff`, `handoff`, `go-public`. Updated `verify` and `pr-ready`. | MIT, CC0 for data |
| Rules by stack (Expo Router, FastAPI) | https://github.com/PatrickJS/awesome-cursorrules | A few lines added to each stack rule file. Written again. Checked against the official docs. | CC0 |
| Read a handoff file at the start of a session | Several of the sources above | `session-start.sh` and the `handoff` skill. | Idea only |
| Test-first guard (Phase 3) | https://github.com/nizos/tdd-guard (found via https://github.com/Abdalkaderdev/awesome-coding-agent-skills) | New `tdd-guard.sh` on Cursor `preToolUse`. tdd-guard asks a model to judge each edit. jt-forge uses a fast git rule: a test file must change first. Off by default. No code copied. | MIT |
| Compound step: turn mistakes into rule proposals (Phase 3) | Dan Shipper, listed at https://prehistoriq.com/stacks/tricks.md | New `compound` skill. Hooks log what they catch. The stop hook asks once for a proposal diff. The agent never edits rules on its own. | Idea only |
| Lint and format after each edit (Phase 3) | https://prehistoriq.com/stacks/tricks.md, https://maxghenis.com/blog/my-claude-code-config/ | New `quality-on-edit.sh` on Cursor `postToolUse` (afterFileEdit has no output). Local tools only. Time limit per tool. | Idea only |
| Stricter coding principles (Phase 3) | https://github.com/multica-ai/andrej-karpathy-skills | `10-coding-principles.mdc` now has surgical changes, no speculative abstraction, simplest code, and stated assumptions. Written again in my own words. | No license (idea only) |
| Second review of a plan before code (Phase 3) | https://maxghenis.com/blog/my-claude-code-config/ | New `plan-review` skill and a read-only `plan-reviewer` subagent (Cursor subagents). | Blog post (idea only) |
| Layer checks (Phase 3) | https://github.com/sverweij/dependency-cruiser, https://github.com/seddonym/import-linter | Default configs for the Expo and FastAPI stacks. Config only: the tools are dev dependencies of each repo. | Tools: MIT (dependency-cruiser), BSD-2-Clause (import-linter). No code copied. |
| Size and complexity limits (Phase 3) | ESLint core rules, Ruff C901 | Warnings by default in verify. `SIZE_STRICT=1` makes them fail. | Config only |
| Self-improving rule loop: a stated rule becomes a reviewed PR (Phase 4) | The owner's request, built on the compound step above. Hook events from https://docs.grok.com/build/agents-window/hooks, skills from https://docs.grok.com/build/agents-window/skills | `remember-detect.sh` (beforeSubmitPrompt), stop hook nudge, `remember` skill, `scripts/propose-rule.sh`, `scripts/sync-global.sh`. | Own work |
| Rule size budget (Phase 4) | Same idea as "keep rules short" in https://prehistoriq.com/stacks/tricks.md | `scripts/rule-budget.sh`, also run by `harness-check.sh`. | Idea only |

## Ideas not used

See the PR text for the list and the reasons. In short: ideas that need Claude Code only (for example plan-mode hooks), a separate agent GitHub account, and a commit footer that names the AI tool. Justin's rules decide: all commits use his own identity.
