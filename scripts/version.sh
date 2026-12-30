#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
plist=dist/iPdf.app/Contents/Info.plist
installed=/Applications/main/iPdf.app/Contents/Info.plist
digest=$(shasum -a 256 Package.swift Sources/iPdf/*.swift Resources/Info.plist Resources/AppIcon.png scripts/*.sh Install.command README.md AGENTS.md | shasum -a 256 | cut -d' ' -f1)
read_key() { plutil -extract "$1" raw "$2"; }
version=$(read_key CFBundleShortVersionString "$plist")
build=$(read_key CFBundleVersion "$plist")
if [[ -f "$installed" ]]; then
    previous=$(read_key CFBundleVersion "$installed")
    if (( previous >= build )); then
        build=$previous
        version=$(read_key CFBundleShortVersionString "$installed")
        if [[ "$(read_key IPdfSourceDigest "$installed" 2>/dev/null || true)" != "$digest" ]]; then
            patch=${version##*.}
            version="${version%.*}.$((patch+1))"
            build=$((build+1))
        fi
    fi
fi
plutil -replace CFBundleShortVersionString -string "$version" "$plist"
plutil -replace CFBundleVersion -string "$build" "$plist"
plutil -insert IPdfSourceDigest -string "$digest" "$plist"
echo "iPdf $version ($build)"
