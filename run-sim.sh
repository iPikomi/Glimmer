#!/bin/sh
# Install the last simulator build and launch it.
set -e
cd "$(dirname "$0")"
APP=$(cat build/simulator-app-path.txt)
BID=$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")
xcrun simctl install booted "$APP"
xcrun simctl launch --terminate-running-process booted "$BID"
