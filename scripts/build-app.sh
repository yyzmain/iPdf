#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
swift build -c release --product iPdf
app=dist/iPdf.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/iPdf" "$app/Contents/MacOS/"
if [[ Resources/AppIcon.png -nt Resources/AppIcon.icns ]]; then bash scripts/build-icon.sh; fi
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
bash scripts/version.sh
codesign --force --sign - "$app"
