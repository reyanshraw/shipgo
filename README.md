<p align="center"><img src="assets/logo-wordmark.svg" alt="shipgo" height="48"></p>

# shipgo

> Cross-platform Git push tool — safe, scriptable, agent-friendly.

[![CI](https://github.com/reyanshraw/shipgo/actions/workflows/ci.yml/badge.svg)](https://github.com/reyanshraw/shipgo/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://github.com/reyanshraw/shipgo/actions/workflows/scorecard.yml/badge.svg)](https://github.com/reyanshraw/shipgo/actions/workflows/scorecard.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

shipgo is a cross-platform Git workflow helper built for safe, repeatable, and automation-friendly development. It helps you push, sync, tag, and manage pull requests without the unsafe defaults that often lead to accidental overwrites.

It ships as:
- a Bash script for macOS/Linux
- a PowerShell script for Windows
- a batch wrapper for CMD

This makes shipgo useful for everyday developer workflows, CI automation, and AI-assisted coding environments.

## Why shipgo?

Git is powerful, but common actions are repetitive and easy to get wrong. shipgo wraps them with
safety rails that work for humans, CI, and AI agents alike:

- **Can't leak secrets** — every commit/push/amend is scanned; findings report `file:line`, never the secret.
- **Can't clobber `main`** — protected branches block push/force/amend/delete; `--yes` alone never unlocks them.
- **Can't lose work** — undo/amend/force/sync save a backup ref first; `recover` and `restore` bring it back.
- **Ships real releases** — semver suggestion, changelog from Conventional Commits, tag + GitHub release in one command.
- **Scriptable** — `--json` on every important command, `--dry-run` everywhere, stable exit codes.

## Install

| Method | Command |
|---|---|
| Script (macOS/Linux/WSL/Git Bash) | `curl -fsSL https://raw.githubusercontent.com/reyanshraw/shipgo/main/install.sh \| bash` |
| Homebrew | `brew install reyanshraw/tap/shipgo` *(after you publish the tap, see `packaging/`)* |
| Scoop (Windows) | `scoop bucket add shipgo https://github.com/reyanshraw/scoop-bucket && scoop install shipgo` |
| npm | `npm i -g shipgo-cli` |
| From a clone | `git clone https://github.com/reyanshraw/shipgo && cd shipgo && make install` |

Windows: `shipgo.ps1` and `shipgo.bat` are thin wrappers that run the full bash implementation through
**Git for Windows**, so every command works identically. (The old native v1.0 scripts are in `legacy/`.)
Keep it current with `shipgo upgrade`, and read the manual with `man shipgo` or `shipgo help <topic>`.

## Quick start

```bash
shipgo start "add dark mode"          # feat/add-dark-mode from origin/main
# ...edit...
shipgo commit -A                      # suggests: feat(ui): add 3 files  -> Enter to accept
shipgo push                           # scans for secrets, then pushes
shipgo pr                             # opens the PR
shipgo release auto                   # next semver + changelog + GitHub release
```

## Safety tour

```bash
shipgo scan --push            # what would a push publish? any secrets?
shipgo --dry-run force        # prints the git commands, runs nothing
shipgo undo && shipgo backups # every rewrite leaves a backup
shipgo recover                # browse the reflog; `recover 3` rescues entry 3 into a branch
```

## Pull requests, conflicts, cleanup

```bash
shipgo pr && shipgo checks    # CI, review, conflicts at a glance
shipgo merge                  # only merges when the checklist passes
shipgo rebase && shipgo conflicts   # guided help if it stops
shipgo stale --delete         # drop merged branches safely
```

## GitHub Action

```yaml
# .github/workflows/shipgo.yml
on: pull_request
jobs:
  guard:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }
      - uses: reyanshraw/shipgo@v1   # secret scan + Conventional Commit policy
```

## Agents and CI

```bash
shipgo config PROTECT_PUSH block
shipgo --json --yes commit -m "fix(api): handle empty body"
shipgo --json scan --push && shipgo --json --yes push
```
Exit codes: `0` ok · `1` error · `2` usage · `3` blocked by safety rule · `4` aborted.
See [docs/agent-workflows.md](docs/agent-workflows.md).

## Protect plain `git` too

```bash
shipgo hooks install   # secret scan on commit/push, protected branches, optional commit-format check
```

## Configuration

`~/.shipgorc` is parsed as data (never executed). A repo can add `.shipgo.yml`, which may only *tighten* safety. See [docs/configuration.md](docs/configuration.md).

## Development

```bash
make lint   # shellcheck
make test   # syntax + smoke + end-to-end tests against throwaway git repos
```

## Documentation

- [docs/manual.md](docs/manual.md) (task guide) · `man shipgo` · [docs/commands.md](docs/commands.md)
- [docs/agent-workflows.md](docs/agent-workflows.md)
- [CHANGELOG.md](CHANGELOG.md)
- [docs/configuration.md](docs/configuration.md)
- [docs/architecture.md](docs/architecture.md)
- [AGENTS.md](AGENTS.md)

## Contributing

Contributions are welcome. Please read:

- [CONTRIBUTING.md](CONTRIBUTING.md)
- [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)

## Security

Shipgo is built with safer Git defaults:

- avoids bare `--force`
- prefers `--force-with-lease`
- checks protected branches like `main`, `master`, and `develop`
- encourages safe automation and human review

Never commit credentials or secrets.

## License

This project is licensed under the [MIT License](LICENSE).
