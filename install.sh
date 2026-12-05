#!/usr/bin/env bash
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
BINDIR="$PREFIX/bin"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$BINDIR"
install -m 755 "$SCRIPT_DIR/tok" "$BINDIR/tok"

printf 'Installed tok to %s/tok\n' "$BINDIR"
case ":${PATH}:" in
  *":$BINDIR:"*) ;;
  *) printf 'Note: add %s to your PATH (e.g. export PATH="%s:$PATH")\n' "$BINDIR" "$BINDIR" ;;
esac
printf 'Run `tok init` to create a starter registry, and `tok doctor` to check your keyring backend.\n'
