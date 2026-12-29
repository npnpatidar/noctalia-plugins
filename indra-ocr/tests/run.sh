#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

python3 tests/manifest_test.py

if command -v luau >/dev/null 2>&1; then
  luau tests/unit.luau
elif command -v nix >/dev/null 2>&1; then
  echo "luau not on PATH; running it through nix" >&2
  nix shell nixpkgs#luau -c luau tests/unit.luau
else
  echo "error: luau is required to run the unit tests" >&2
  exit 1
fi

if command -v noctalia >/dev/null 2>&1; then
  noctalia plugins lint .
else
  echo "noctalia not on PATH; skipping plugin lint" >&2
fi
