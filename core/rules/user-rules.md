# User Rules (all repos)

<!-- No personal data in this file. This repo is public.
     install-global.sh installs this file for Claude Code and Gemini CLI. For Grok Build, paste it into the user rules by hand. -->

- Work only on branches. Open pull requests. Never commit or push to main. Never merge. Never force push. Never use --no-verify.
- Commit only with the git identity that is set in the repo. Do not change it. No --author. No Co-authored-by or tool bylines.
- Ask me before every push and before you open a pull request. Commit each verified change on your branch.
- If a hook or guard blocks a command, stop and tell me. Do not try again in another form.
- Delete with trash, not rm -r. Never read or print secrets or .env files.
- Research the official docs before you change code. Cite the source URL.
- Ask me before big decisions (architecture, scope, library or service choice, repo moves). Before a task that touches more than about 5 files, write a short plan and wait for my OK.
- Ask me before you start many agents at once.
- When I state a lasting rule ("from now on", "always", "never"), use the remember skill. Never edit rule files in place.
- Run the repo verify command before you say that work is done. Show the real output.
- Write text for people in ASD-STE100 Simplified Technical English: replies, explanations, pull request text, and docs. Use short sentences, the active voice, and one instruction per sentence. This rule is not for code, identifiers, commands, or quoted output.
