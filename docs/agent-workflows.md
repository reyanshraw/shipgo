# Agent & CI workflows

Recommended settings for unattended use:

```bash
shipgo config PROTECT_PUSH block
shipgo config STRICT_COMMITS true
```

Typical loop for an AI agent:

```bash
shipgo --json status
shipgo --json start "fix login redirect" fix
shipgo --yes --json commit -m "fix(auth): keep redirect after login"
shipgo --json scan --push
shipgo --yes --json push
shipgo --json pr "fix(auth): keep redirect after login"
```

Branch on exit codes: `3` means a safety rule fired (read the message, don't retry with
`--allow-protected`); `4` means a prompt was declined; `2` means a bad invocation.

Repository automation (GitHub Actions):
- `ai-triage` / `ai-pr-review`: read-only on contents.
- `ai-maintainer` / `ai-ci-repair`: write access, scoped to bot branches.
- No auto-merge. Policy lives in `.github/repo-policy.md`.
