#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${1:-0.1.0}"
APP_PATH="build/Build/Products/Release/PaintDropPro.app"
DMG_NAME="PaintDropPro-${VERSION}.dmg"
STAGE_DIR="build/dmg-stage"

if [[ ! -d "$APP_PATH" ]]; then
    echo "Error: $APP_PATH not found. Run 'make universal' first." >&2
    exit 1
fi

rm -rf "$STAGE_DIR" "$DMG_NAME"
mkdir -p "$STAGE_DIR"

cp -R "$APP_PATH" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
    -volname "PaintDrop Pro ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_NAME"

rm -rf "$STAGE_DIR"

SHA256=$(shasum -a 256 "$DMG_NAME" | awk '{print $1}')
echo "Created $DMG_NAME"
echo "SHA256: $SHA256"
