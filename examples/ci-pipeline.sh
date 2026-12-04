#!/usr/bin/env bash
# Unattended pipeline: blocks on protected branches and leaked secrets.
set -euo pipefail
shipgo config PROTECT_PUSH block
shipgo --yes --json scan --push
shipgo --yes --json push
