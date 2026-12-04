#!/usr/bin/env bash
set -euo pipefail
echo "== syntax ==";    bash tests/test-syntax.sh
echo "== smoke ==";     bash tests/test-commands.sh
echo "== workflows =="; bash tests/test-workflows.sh
echo "Tests OK"
