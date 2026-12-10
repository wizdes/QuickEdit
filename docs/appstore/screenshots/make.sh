#!/bin/bash
# Makes the App Store screenshots (2880 x 1800) from the real app, off screen.
# Works with the screen locked. Output: docs/appstore/screenshots/*.png
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"
./build.sh only QuickEditTests/AppStoreScreenshotTests
SRC="$HOME/Library/Containers/dev.yili.QuickEdit.debug/Data/tmp/AppStoreShots"
cp "$SRC"/*.png docs/appstore/screenshots/
for f in docs/appstore/screenshots/*.png; do
    sips -g pixelWidth -g pixelHeight "$f" | tail -2 | tr '\n' ' '; echo " $f"
done
