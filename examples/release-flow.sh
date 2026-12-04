#!/usr/bin/env bash
# Usage: release-flow.sh [auto|major|minor|patch|vX.Y.Z]
set -euo pipefail
shipgo sync
shipgo next-version
shipgo release "${1:-auto}"
