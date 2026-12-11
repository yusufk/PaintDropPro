#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-Release}"

if [[ ! -d "PaintDropPro.xcodeproj" ]] || [[ "project.yml" -nt "PaintDropPro.xcodeproj" ]]; then
    if command -v xcodegen >/dev/null 2>&1; then
        xcodegen generate
    fi
fi

echo "Building PaintDrop Pro ($CONFIG)..."
xcodebuild \
    -project PaintDropPro.xcodeproj \
    -scheme PaintDropPro \
    -configuration "$CONFIG" \
    ONLY_ACTIVE_ARCH=YES \
    -derivedDataPath build \
    build | tail -n 5

APP_PATH="build/Build/Products/${CONFIG}/PaintDropPro.app"
echo "Launching $APP_PATH..."
open "$APP_PATH"
