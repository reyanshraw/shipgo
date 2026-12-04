#!/usr/bin/env bash
# Install shipgo (+ bash completion) from a local clone.
set -euo pipefail
PREFIX="${PREFIX:-/usr/local}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sudo_cmd=""
[ -w "$PREFIX/bin" ] || sudo_cmd="sudo"
$sudo_cmd mkdir -p "$PREFIX/bin"
$sudo_cmd install -m 0755 "$here/shipgo.sh" "$PREFIX/bin/shipgo"
echo "Installed: $PREFIX/bin/shipgo"
comp="${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions"
mkdir -p "$comp"
install -m 0644 "$here/shipgo-completion.bash" "$comp/shipgo"
echo "Completion: $comp/shipgo"
$sudo_cmd mkdir -p "$PREFIX/share/man/man1"
$sudo_cmd install -m 0644 "$here/man/shipgo.1" "$PREFIX/share/man/man1/shipgo.1"
echo "Man page: man shipgo"
echo "Next: shipgo doctor"
