#!/bin/sh
set -eu
cd "$(dirname "$0")"
contents="build/Akiflow Floating.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" build/module-cache
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx13.0" -module-cache-path build/module-cache Sources/*.swift -o "$contents/MacOS/AkiflowFloating"
cp Info.plist "$contents/Info.plist"
cp Resources/AppIcon.icns "$contents/Resources/"
codesign --force --sign - "build/Akiflow Floating.app"
