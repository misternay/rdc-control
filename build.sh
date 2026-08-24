#!/usr/bin/env bash
# Build RDCControl.app (requires Xcode Command Line Tools).
set -euo pipefail
cd "$(dirname "$0")"

APP="build/RDCControl.app"
BIN="$APP/Contents/MacOS/RDCControl"

mkdir -p "$(dirname "$BIN")"
xcrun swiftc -swift-version 5 -O RDCControl.swift -o "$BIN"
cp packaging/Info.plist "$APP/Contents/Info.plist"

echo "Built $APP"
