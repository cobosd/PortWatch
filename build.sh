#!/bin/bash
# Builds PortWatch.app into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/PortWatch.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0" \
    -o "$APP/Contents/MacOS/PortWatch" Sources/*.swift
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/MenuIcon.png Resources/MenuIcon@2x.png Resources/Fonts/* "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
    pkill -x PortWatch 2>/dev/null || true
    rm -rf /Applications/PortWatch.app
    cp -R "$APP" /Applications/PortWatch.app
    open /Applications/PortWatch.app
    echo "Installed and launched /Applications/PortWatch.app"
fi
