# Agent Guide — shipgo

## Overview
`shipgo` is a Git workflow CLI. Files: `shipgo.sh` (reference), `shipgo.ps1`, `shipgo.bat`,
`shipgo-completion.bash`. Docs live in `docs/`.

## Build / test
```bash
make lint
make test
```

## Code style
- Bash: `shellcheck -x`, 2-space indent, bash 3.2 compatible (no associative arrays, no `mapfile`).
- Every mutating git call must go through `run` so `--dry-run` works.
- New commands need: a function, a `main` case entry, usage text, completion entry, and a test.
- PowerShell: PSScriptAnalyzer, approved verbs. CMD: no delayed expansion unless required.

## Security
- Always `--force-with-lease`; never bare `--force`.
- Never print secrets (the scanner reports `file:line` only).
- Never commit credentials or tokens.
- AI write actions pass the Safety Gate in `.github/repo-policy.yml`.

## Commit / PR rules
Conventional Commits. PRs reference an issue and pass CI. `main` is protected; use `fix/*` or `feat/*`.

## Agent boundaries
- Read: any file.
- Write: only via `.github/workflows/ai-*.yml`.
- Never push directly to `main`.
