#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == "--quit" ]] && pgrep -fx /Applications/main/iPdf.app/Contents/MacOS/iPdf >/dev/null; then
    osascript -e 'tell application "/Applications/main/iPdf.app" to quit'
    for attempt in {1..30}; do
        if ! pgrep -x iPdf >/dev/null; then break; fi
        sleep 0.1
    done
fi
if pgrep -x iPdf >/dev/null; then echo '请先退出 iPdf'; exit 1; fi
bash scripts/build-app.sh
mkdir -p /Applications/main
ditto dist/iPdf.app /Applications/main/iPdf.app
codesign --verify --strict /Applications/main/iPdf.app
cmp dist/iPdf.app/Contents/Info.plist /Applications/main/iPdf.app/Contents/Info.plist
cmp dist/iPdf.app/Contents/MacOS/iPdf /Applications/main/iPdf.app/Contents/MacOS/iPdf
cmp dist/iPdf.app/Contents/Resources/AppIcon.icns /Applications/main/iPdf.app/Contents/Resources/AppIcon.icns
# ditto preserves the old bundle timestamp, so Finder may reuse a stale icon.
touch /Applications/main/iPdf.app
registrar=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ -x "$registrar" ]]; then
    "$registrar" -f /Applications/main/iPdf.app
fi
echo '安装完成：/Applications/main/iPdf.app'
