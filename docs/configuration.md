# Configuration

File: `~/.shipgorc` (override with `SHIPGO_CONFIG`). It is parsed as plain `KEY="value"`
lines and **never executed**; unknown keys are ignored.

| Key | Default | Meaning |
|---|---|---|
| `DEFAULT_REMOTE` | `origin` | Remote used when a branch has none configured |
| `DEFAULT_BASE` | `main` | Base for `start`, `compare`, `release` checks, `cleanup` |
| `PROTECTED_BRANCHES` | `main master develop` | Branches guarded from push/force/amend/delete |
| `PROTECT_PUSH` | `confirm` | `confirm` (ask on a TTY, else block), `block`, or `allow` |
| `CONFIRM_FORCE` | `true` | Ask before force-pushing |
| `SECRET_SCAN` | `true` | Scan before commit/push/amend |
| `AUTO_BRANCH` | `true` | Offer a new branch when committing on a protected branch |
| `STRICT_COMMITS` | `false` | Reject non-Conventional-Commit messages |
| `REQUIRE_SIGNING` | `false` | Block commits unless `commit.gpgsign` is on (repo config may set it to true, never false) |
| `ALLOWED_EMAILS` | _(empty)_ | Space-separated globs, e.g. `*@corp.com`; commits with another email are blocked |
| `MERGE_METHOD` | `squash` | Default for `shipgo merge` (`squash`, `merge`, `rebase`) |
| `CHANGELOG_FILE` | `CHANGELOG.md` | File that `release` updates (only if it exists; `--changelog` creates it, `--no-changelog` skips) |

```bash
shipgo config                      # show everything
shipgo config PROTECT_PUSH block   # set (validated)
shipgo init-config                 # write a starter file
```

Environment: `SHIPGO_YES=1` (same as `--yes`), `SHIPGO_CONFIG`, `NO_COLOR`.
`--yes` never unlocks a protected branch; only `--allow-protected` does.

## Per-repo config: `.shipgo.yml`

Flat `KEY: value` lines at the repo root, same keys as above. Because a cloned repo is
untrusted input, **it can only tighten safety**:

```yaml
PROTECTED_BRANCHES: main release/*   # merged with your global list; globs allowed
PROTECT_PUSH: block                  # ok. "allow" is ignored with a warning
STRICT_COMMITS: true
SECRET_SCAN: false                   # ignored with a warning
```

Precedence: defaults < `~/.shipgorc` < `.shipgo.yml`.

## Git hooks

```bash
shipgo hooks install     # pre-commit (secret scan), commit-msg (if STRICT_COMMITS), pre-push (protected branches + scan)
shipgo hooks status
shipgo hooks uninstall   # restores any hook it replaced (--force install saves it as <hook>.pre-shipgo)
```
Hooks protect plain `git commit` / `git push` too. Git owns stdin during a push, so hooks can't
prompt: a protected-branch push is blocked unless you run `SHIPGO_ALLOW_PROTECTED=1 git push`.
When you use `shipgo push`, shipgo has already run the same checks and the hooks stand aside.
