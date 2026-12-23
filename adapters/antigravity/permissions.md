# Permission rules for Antigravity

Antigravity has no documented settings file for the permission rules of the app. So jt-forge cannot install them. Enter them by hand.

The hooks enforce the full policy without these rules. The rules are a second layer. They mirror `adapters/claude/settings.repo.json`.

## Enter the rules

1. Open **Settings** > **Permissions**.
2. Add each line below to the list that its heading names.

When two rules match, the order is Deny, then Ask, then Allow.

### Ask

```text
command(git push)
command(gh pr create)
```

### Deny

```text
read_file(.env)
read_file(.env.local)
read_file(.env.development)
read_file(.env.production)
read_file(id_rsa)
read_file(id_ed25519)
read_file(credentials.json)
read_file(secrets.json)
```

A relative path starts at the workspace folder. So these rules cover the top folder of a project only. When the terminal sandbox is on, the documentation tells you to use absolute paths. Then write the full path of each file.

### Allow

```text
command(git status)
command(git diff)
command(git log)
command(git branch)
command(git switch)
command(git add)
command(git commit)
command(./scripts/verify)
command(./scripts/check-author.sh)
command(./scripts/trash)
```

An Allow rule also applies outside the terminal sandbox. Leave out a command if you do not want this.

## What the rules cannot mirror

The documentation shows no file patterns for `read_file`. So these names have no rule here: `.env.*.local`, `*.pem`, `*.key`, `id_rsa.*`, `id_ed25519.*`, `*.p8`, `*.p12`, `*.jks`, `*.mobileprovision`, `*.keystore`. The `guard-read` and `guard-shell` hooks cover them.

Source: https://antigravity.google/docs/permissions
