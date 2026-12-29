#!/bin/bash
# Runs the tests, then builds "build/Internet Notifier.app".
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 Sources/ConnectionTracker.swift Tests/main.swift -o build/tests
./build/tests
APP="build/Internet Notifier.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" Sources/*.swift -o "$APP/Contents/MacOS/InternetNotifier"
codesign --force --sign - "$APP"
echo "Built $APP"
