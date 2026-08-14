#!/usr/bin/env sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT="$ROOT/build"
mkdir -p "$OUT"

solc --bin --abi --optimize --output-dir "$OUT" "$ROOT/BlockWindowRateLimit.sol"
printf 'artifacts written to %s\n' "$OUT"
