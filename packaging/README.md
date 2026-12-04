# Packaging

| Channel | Files | Publish |
|---|---|---|
| Homebrew | `homebrew/shipgo.rb` | Put in a tap repo (`homebrew-tap/Formula/`); set `sha256` to `curl -L <tarball> \| shasum -a 256` |
| Scoop | `scoop/shipgo.json` | Put in a bucket repo (`bucket/`); `checkver`/`autoupdate` keep it current |
| npm | `npm/` | `cd packaging/npm && npm publish` (`prepack` bundles shipgo.sh). Check the name `shipgo-cli` is free |
| Script | `../install.sh` | `curl -fsSL .../install.sh \| bash` |
| Windows | `../shipgo.ps1`, `../shipgo.bat` | Wrappers around the bash implementation via Git for Windows |
