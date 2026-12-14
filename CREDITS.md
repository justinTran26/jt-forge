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

## Ideas not used

See the PR text for the list and the reasons. In short: ideas that need Claude Code only (for example plan-mode hooks), a separate agent GitHub account, and a commit footer that names the AI tool. Justin's rules decide: all commits use his own identity.
