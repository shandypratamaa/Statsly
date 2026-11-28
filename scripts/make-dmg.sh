#!/bin/bash
# Packs Statsly.app into a drag-to-Applications disk image.
# Usage: scripts/make-dmg.sh <path to Statsly.app> <output .dmg>
set -euo pipefail
APP="$1"
OUT="$2"

WORK="$(mktemp -d -t statsly-dmg)"
cleanup() {
    # Only ever remove the temporary folder made above.
    case "$WORK" in
        */statsly-dmg.*) rm -rf "$WORK" ;;
    esac
}
trap cleanup EXIT

STAGE="$WORK/Statsly"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Statsly.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Statsly" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$OUT" >/dev/null
echo "Built $OUT"
