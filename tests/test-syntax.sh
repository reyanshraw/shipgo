#!/usr/bin/env bash
set -euo pipefail
bash -n shipgo.sh
bash -n shipgo-completion.bash
for f in scripts/*.sh tests/*.sh; do bash -n "$f"; done
echo "syntax OK"
