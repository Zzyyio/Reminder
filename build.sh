#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=${1:-Island.app}
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
xcrun swiftc -parse-as-library -O -swift-version 5 -target "$(uname -m)-apple-macos15.0" -module-cache-path "$PWD/.cache" Sources/*.swift -o "$app/Contents/MacOS/Island"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
