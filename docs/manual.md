# shipgo manual

Task-oriented guide, in the spirit of the `git` docs. Reference: `man shipgo`, `shipgo help <topic>`.

## 1. Your first day
```bash
shipgo doctor                # what's installed, who you are
shipgo identity              # name, email, signing
shipgo hooks install         # protect plain `git` too (optional)
shipgo start "fix login"     # fix/fix-login from origin/main
shipgo commit -A             # suggests a Conventional Commit
shipgo push && shipgo pr
```

## 2. Reviewing and merging
```bash
shipgo checks      # draft? conflicts? CI? review?  (exit 1 = not ready)
shipgo merge       # squash by default; refuses if the checklist fails
```

## 3. When Git gets scary
| Situation | Command |
|---|---|
| Last commit was wrong | `shipgo undo` |
| Rebase/merge stopped with conflicts | `shipgo conflicts` (then `--continue` / `--abort`) |
| Lost work after a reset | `shipgo recover` or `shipgo backups` |
| Pushed a secret | rotate the secret first, then `shipgo scan --all` and rewrite history |

## 4. Branch hygiene
`shipgo stale` lists merged, idle (30+ days) and upstream-gone branches; `shipgo stale --delete` removes merged ones safely.

## 5. Releasing
```bash
shipgo next-version
shipgo release auto          # changelog + CHANGELOG.md + tag + GitHub release
```

## 6. Teams, CI and agents
- `PROTECT_PUSH=block`, `STRICT_COMMITS=true`, `ALLOWED_EMAILS="*@corp.com"`, `REQUIRE_SIGNING=true`.
- Per-repo `.shipgo.yml` can only tighten.
- GitHub Action: `uses: reyanshraw/shipgo@v1` (secret scan + Conventional Commit policy on PRs).
- `--json` + exit codes (`3` = blocked) make it scriptable.

## 7. Updating and installing
`shipgo upgrade` (script installs) · `brew upgrade shipgo` · `scoop update shipgo` · `npm update -g shipgo-cli`.
