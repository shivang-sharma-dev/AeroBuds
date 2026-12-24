#!/bin/bash
# Replaces /Applications/Aero Buds.app with the build in dist/. The old app goes to the Trash.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Aero Buds.app"
DEST="/Applications/Aero Buds.app"
[ -d "$APP" ] || { echo "Run scripts/verify.sh first."; exit 1; }
pkill -x AeroBuds 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x AeroBuds >/dev/null || break; sleep 0.3; done
[ -d "$DEST" ] && mv "$DEST" "$HOME/.Trash/Aero Buds $(date +%Y%m%d-%H%M%S).app"
ditto "$APP" "$DEST"
open "$DEST"
echo "Installed: $DEST"
