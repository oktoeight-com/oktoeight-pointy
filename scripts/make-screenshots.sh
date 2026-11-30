#!/bin/bash
# Renders the README screenshots and the banner into .github/ with the app's --demo-shots mode.
# Run it after a change to the toolbar, the hands or the ink, and commit the new images.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift build
binary=.build/debug/Pointy
# An older build without the demo mode would start Pointy as a normal app instead.
grep -qa -- "--demo-shots" "$binary" || { echo "This build has no --demo-shots mode" >&2; exit 1; }

framework=$(dirname "$(find .build/artifacts -name Sparkle.framework -maxdepth 6 | head -1)")
out=$(mktemp -d)
DYLD_FRAMEWORK_PATH="$framework" "$binary" --demo-shots "$out"

mkdir -p .github/screenshots
for shot in draw highlight draw-line tap numbers notes spotlight shapes loupe whiteboard shortcuts hands; do
    mv "$out/$shot.jpg" ".github/screenshots/$shot.jpg"
done
mv "$out/banner.jpg" .github/banner.jpg
rmdir "$out"
echo "Updated .github/banner.jpg and .github/screenshots/"
