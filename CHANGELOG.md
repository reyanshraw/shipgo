# Changelog

## 1.1.0
### Added
- Safety: secret scanner (`scan`, auto-run before commit/push/amend), hard protected-branch
  blocking, `--allow-protected`, `PROTECT_PUSH`, automatic backup refs.
- Smart `commit` (inferred Conventional Commit), `start` branches, auto-branch off protected branches.
- Real releases: `next-version`, `changelog`, `release` (annotated tag + GitHub release via `gh`).
- Recovery: `recover`, `backups`, `restore`.
- `--dry-run` for every mutating command, `--json` output, documented exit codes.
- End-to-end test suite; CI now runs tests on Linux and macOS.

- `dash` full-screen dashboard (status, branches, log) with one-key push/sync/commit/undo.
- `hooks install|uninstall|status` for pre-commit, commit-msg and pre-push protection.
- Per-repo `.shipgo.yml` (can only tighten safety); glob support in `PROTECTED_BRANCHES`.
- `release` now updates `CHANGELOG.md` automatically (`CHANGELOG_FILE`).

- `checks` / `merge`: PR checklist (draft, conflicts, CI, review) and a merge that requires it.
- `rebase` + `conflicts` guided conflict helper (`--ours/--theirs/--continue/--abort`).
- `stale` branch report with safe `--delete`; `lint-commits`; `standup`.
- `identity` check, SSH/GPG signing setup, `REQUIRE_SIGNING` and `ALLOWED_EMAILS` guards (also in the pre-commit hook).
- `upgrade` self-update with `--check`; `help <topic>`; man page (`man shipgo`) and `docs/manual.md`.
- GitHub Action (`action.yml`): secret scan + Conventional Commit policy on PRs.
- Packaging: Homebrew formula, Scoop manifest, npm package, working `install.sh`.
- Windows `shipgo.ps1` / `shipgo.bat` now run the full bash implementation via Git for Windows (v1.0 scripts moved to `legacy/`).

### Fixed
- `open`/`compare` produced `.git` URLs for SSH remotes; GitLab compare URL.
- `fetch <remote>` always failed.
- `force` could push to protected branches with `SHIPGO_YES=1`.
- `tag`, `del`, `tag-del` ignored `DEFAULT_REMOTE`.
- `wip` skipped hooks and could commit secrets.
- Config file was `source`d (code execution); now parsed as data and validated.
- `sync` failed on branches with no upstream; `release` was only an alias for `tag`.
- `cleanup` excluded any branch containing "develop".
- Broken docs, misnamed `Makefile`/`.shellcheckrc`, bad `.gitignore`, wrong args in release workflow.
