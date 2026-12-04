#!/usr/bin/env bash
set -euo pipefail
shipgo="$PWD/shipgo.sh"
want=$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$shipgo" | head -1)
out=$(bash "$shipgo" version)
[[ "$out" == "shipgo $want" ]] || { echo "version failed: $out"; exit 1; }
bash "$shipgo" help | grep -q "EXIT CODES" || { echo "help failed"; exit 1; }
echo "command smoke tests passed"
