#!/usr/bin/env bash
set -euo pipefail
shipgo --json status
shipgo push
shipgo sync
