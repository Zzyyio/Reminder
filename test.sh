#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .cache
xcrun swiftc -parse-as-library -module-cache-path "$PWD/.cache" Sources/{IslandWindow,Panel,Store}.swift Tests/Preview.swift -o .cache/preview
.cache/preview
