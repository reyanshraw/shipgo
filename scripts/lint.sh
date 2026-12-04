#!/usr/bin/env bash
set -euo pipefail
echo "== shellcheck =="
shellcheck -x shipgo.sh shipgo-completion.bash scripts/*.sh tests/*.sh
if command -v shfmt >/dev/null 2>&1; then
  echo "== shfmt (advisory) =="
  shfmt -d -i 2 shipgo.sh scripts/*.sh tests/*.sh || echo "shfmt: formatting differences (run: make fmt)"
fi
echo "Lint OK"
