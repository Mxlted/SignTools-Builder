#!/bin/bash
# Local AppKit smoke test. Requires a logged-in Mac desktop, no Accessibility access.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
sources=()
for source in macos/*.swift; do
    if [[ "$source" != macos/Main.swift ]]; then sources+=("$source"); fi
done
minimum=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' macos/Info.plist)
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macosx$minimum" -module-name BuilderWindowTests \
    "${sources[@]}" tests/WindowTests.swift -o "$stage/BuilderWindowTests"
HOME="$stage" CFFIXED_USER_HOME="$stage" "$stage/BuilderWindowTests"
