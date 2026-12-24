#!/bin/bash
# Builds dist/Aero Buds.app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CARGO="${CARGO:-$HOME/.cargo/bin/cargo}"
APP="$ROOT/dist/Aero Buds.app"

"$CARGO" build --release --offline --target aarch64-apple-darwin --manifest-path "$ROOT/core/Cargo.toml"
# SwiftPM does not see a changed Rust library: without the old binary it links again.
BIN_DIR="$(swift build -c release --package-path "$ROOT/app" --show-bin-path)"
rm -f "$BIN_DIR/AeroBuds"
swift build -c release --package-path "$ROOT/app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/AeroBuds" "$APP/Contents/MacOS/AeroBuds"
cp "$ROOT/app/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built: $APP"
