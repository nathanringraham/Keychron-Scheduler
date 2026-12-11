#!/bin/bash
# For app updates, use ./install.sh to build, replace, and relaunch the installed copy.
set -euo pipefail
cd "$(dirname "$0")"
name=$(plutil -extract CFBundleName raw Info.plist)
executable=$(plutil -extract CFBundleExecutable raw Info.plist)
bundle="$name.app"
output="${1:-$bundle}"
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/$bundle/Contents/MacOS" "$staging/$bundle/Contents/Resources"
cp Resources/AppIcon.icns "$staging/$bundle/Contents/Resources/"
cp Info.plist "$staging/$bundle/Contents/"
arch=$(uname -m)
swiftc -O -target "$arch-apple-macos13.0" -module-cache-path "$staging/module-cache" \
    Sources/Keyboard.swift Sources/VIALighting.swift Sources/AppUpdate.swift Sources/UpdateInstaller.swift \
    Sources/UpdateProgressWindow.swift Sources/LoginLaunchAgent.swift Sources/main.swift \
    -o "$staging/$bundle/Contents/MacOS/$executable"
codesign --force --sign - "$staging/$bundle"
ditto "$staging/$bundle" "$output"
