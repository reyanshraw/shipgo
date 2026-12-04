# Commands

Global options work before or after the command: `--json`, `-n/--dry-run`, `-y/--yes`,
`-q/--quiet`, `--no-scan`, `--allow-protected`, `--no-color`.

## Daily
| Command | What it does |
|---|---|
| `status` (`st`) | Branch, upstream, ahead/behind, staged/unstaged/untracked, last tag |
| `start <name> [type]` | New `type/slug` branch from `origin/<DEFAULT_BASE>` |
| `commit` (`c`) | Smart Conventional Commit. Flags: `-m` `-t` `-s` `-a` (tracked) `-A` (all) `--breaking` |
| `push` (`p`) | Push current branch; secret-scanned; refuses when behind |
| `sync` | fetch + `pull --rebase --autostash` + push |
| `pr [title]` / `draft-pr` / `mr` | Open GitHub PR / draft / GitLab MR (no browser in `--json` or non-TTY) |

## Pull requests & branch hygiene
| Command | What it does |
|---|---|
| `checks` | PR checklist via `gh`: draft, conflicts, CI (failing/pending), review. Exit 1 = not ready |
| `merge [--squash\|--merge\|--rebase] [--delete-branch] [--force-checks]` | Merge only if the checklist passes; conflicts/drafts can never be forced |
| `rebase [base]` | Rebase onto `origin/<base>` with backup + autostash; shows the conflict helper if it stops |
| `conflicts [--continue\|--abort\|--ours F\|--theirs F]` | Guided help during a stopped rebase/merge/cherry-pick |
| `stale [--days N] [--delete]` | Merged, idle, or upstream-gone branches; `--delete` removes merged ones safely |
| `lint-commits [range]` | Check Conventional Commits (exit 3 if any fail) |
| `standup [--days N]` | What you committed recently |

## Identity & updates
| Command | What it does |
|---|---|
| `identity` / `identity sign ssh` | Show/verify name, email, signing; enable SSH commit signing |
| `upgrade [--check] [--force]` | Self-update (syntax-checked, old copy kept as `.bak`) |
| `help <topic>` / `man` | Detailed help per command / the man page |

## Safety & recovery
| Command | What it does |
|---|---|
| `scan [--all\|--push\|--range A...B]` | Look for credentials in staged / working-tree / outgoing changes |
| `force` (`f`) | `--force-with-lease`; blocked on protected branches |
| `amend [-m msg]` | Amend; force-pushes with lease only if the commit was already pushed |
| `hooks install\|uninstall\|status` | Git hooks so plain `git` gets the same protection |
| `undo` | Soft-undo last commit |
| `recover [n]` | List reflog; `recover n` puts entry *n* on a new `shipgo-recover/*` branch |
| `backups` / `restore <n>` | Every undo/amend/force/sync saves `refs/shipgo/backup/*` first |

## Releases
| Command | What it does |
|---|---|
| `next-version` | Suggest next semver from commits (`feat!`/BREAKING→major, `feat`→minor, else patch) |
| `changelog [from] [to]` | Markdown grouped by Breaking / Features / Fixes / Performance / Docs / Other |
| `release <v\|auto\|major\|minor\|patch>` | Annotated tag with changelog, push, then `gh release create`. Flags: `--draft` `--prerelease` `--notes-file F` `--title T` `--no-gh` `--changelog` `--no-changelog`. Also prepends the notes to `CHANGELOG.md` (committed and pushed before tagging) |
| `tag <n> [msg]`, `tag-list`, `tag-del <n>` | Plain tag helpers |

## Other
`up` `all` `tags` `dry` `del` `remote` `pull` `fetch [remote]` `prune` `cleanup [base] [--gone]`
`wip` `stash` `stash-pop` `info` `log [n]` `branches` `ahead` `behind` `whoami` `doctor` `ping`
`open` `compare [base]` `config` `init-config` `init` `clone` `menu` `help` `version`

## Exit codes
| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Error |
| 2 | Usage error |
| 3 | Blocked by a safety rule (protected branch, secret scan, dirty tree) |
| 4 | Aborted at a confirmation prompt |

## JSON output
With `--json`, stdout holds exactly one JSON object per command and human messages go to stderr.
Failures look like `{"ok":false,"error":"...","code":3}`. Secret-scan blocks add `"findings":[...]`
(file:line only; secrets are never echoed). Supported: `status` `push` `up` `commit` `start` `scan`
`release` `changelog` `next-version` `tag-list` `doctor` `whoami` `open` `compare` `version` and
the simple action commands (`{"ok":true,"action":"..."}`).
