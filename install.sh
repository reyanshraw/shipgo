#!/usr/bin/env bash
# shipgo installer — curl -fsSL https://raw.githubusercontent.com/reyanshraw/shipgo/main/install.sh | bash
# Env: PREFIX (default /usr/local, falls back to ~/.local), SHIPGO_REF (default main), SHIPGO_BASE_URL (override)
set -euo pipefail
REF="${SHIPGO_REF:-main}"
BASE="${SHIPGO_BASE_URL:-https://raw.githubusercontent.com/reyanshraw/shipgo/$REF}"
PREFIX="${PREFIX:-/usr/local}"
command -v git >/dev/null 2>&1 || { echo "git is required." >&2; exit 1; }
fetch() { if command -v curl >/dev/null 2>&1; then curl -fsSL "$1" -o "$2"; elif command -v wget >/dev/null 2>&1; then wget -qO "$2" "$1"; else echo "curl or wget is required." >&2; exit 1; fi; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "==> Downloading shipgo ($REF)"
fetch "$BASE/shipgo.sh" "$tmp/shipgo"
fetch "$BASE/shipgo-completion.bash" "$tmp/completion" || true
fetch "$BASE/man/shipgo.1" "$tmp/shipgo.1" || true
bash -n "$tmp/shipgo" || { echo "Downloaded script failed a syntax check; aborting." >&2; exit 1; }
if [ ! -w "$PREFIX/bin" ] 2>/dev/null && [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1 && [ -t 0 ]; then SUDO=sudo; else PREFIX="$HOME/.local"; SUDO=""; fi
else SUDO=""; fi
$SUDO mkdir -p "$PREFIX/bin"
$SUDO install -m 0755 "$tmp/shipgo" "$PREFIX/bin/shipgo"
echo "==> Installed $PREFIX/bin/shipgo"
if [ -s "$tmp/completion" ]; then
  comp="${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions"
  mkdir -p "$comp" && install -m 0644 "$tmp/completion" "$comp/shipgo" && echo "==> Completion: $comp/shipgo"
fi
if [ -s "$tmp/shipgo.1" ]; then
  $SUDO mkdir -p "$PREFIX/share/man/man1" && $SUDO install -m 0644 "$tmp/shipgo.1" "$PREFIX/share/man/man1/shipgo.1" && echo "==> Man page: man shipgo"
fi
case ":$PATH:" in *":$PREFIX/bin:"*) ;; *) echo "Add to PATH:  export PATH=\"$PREFIX/bin:\$PATH\"" ;; esac
echo "Done. Next: shipgo doctor   |   shipgo dash"
