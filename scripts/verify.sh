#!/bin/bash
# Tests the core, builds the app and runs its self test. Everything lands in reports/. It installs nothing.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/reports"
CARGO="${CARGO:-$HOME/.cargo/bin/cargo}"
mkdir -p "$OUT"
{
  set -e
  sw_vers; swift --version 2>&1; "$CARGO" --version
  echo "== core tests"
  "$CARGO" test --offline --manifest-path "$ROOT/core/Cargo.toml"
  echo "== build"
  "$ROOT/scripts/build.sh"
  echo "== self test"
  "$ROOT/dist/Aero Buds.app/Contents/MacOS/AeroBuds" --selftest "$OUT"
} 2>&1 | tee "$OUT/verify.log"
STATUS=${PIPESTATUS[0]}
echo "RESULT: $([ "$STATUS" -eq 0 ] && echo OK || echo "FAILED ($STATUS)")" | tee -a "$OUT/verify.log"
exit "$STATUS"
