# Architecture

- `shipgo.sh` is the reference implementation (bash 3.2+, so it works on stock macOS).
  `shipgo.ps1` / `shipgo.bat` are the Windows entry points.
- Every mutating git call goes through `run`, which is what makes `--dry-run` work everywhere.
- Safety layers, in order: protected-branch guard → secret scan → confirmation → automatic
  backup ref → the git command (`--force-with-lease`, never bare `--force`).
- Output: human text on stdout; with `--json`, one JSON object on stdout and messages on stderr.
- Config is data, not code (see `docs/configuration.md`).
- Tests (`tests/test-workflows.sh`) run against real throwaway repos with a local bare remote.
