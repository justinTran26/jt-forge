---
name: go-public
description: Use before a private GitHub repo becomes public. Scans the whole git history for secrets and checks the README, license, and description.
---

Making a repo public publishes its full history, not only the current files.

1. Clone a mirror in a temp folder: `git clone --mirror <repo-url> /tmp/<name>.git`.
2. Scan all history: `gitleaks git /tmp/<name>.git --redact`. If gitleaks is not installed, stop and tell the user.
3. List sensitive file names that were ever committed: `git -C /tmp/<name>.git log --all --name-only --format= | sort -u | grep -E '(^|/)\.env($|\.)|\.pem$|\.p8$|\.p12$|\.jks$|\.mobileprovision$|id_rsa|credentials'`. Ignore `.env.example`.
4. For each hit, decide: fake or placeholder (fine), public by design (fine, note it), or real. If real: stop. Tell the user to rotate the key first. Then rewrite history or keep the repo private.
5. Check: README says what the repo is. A license file exists (ask the user which license if none). A description is set. No licensed assets (fonts, images) are in the repo.
6. Never print a full secret. Report file, line, and the rule name only.
7. Do not change the repo visibility. Report the result. The user makes that change.
