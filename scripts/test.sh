#!/bin/sh
# Runs the session tests. Nothing is locked or put to sleep.
set -e
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 6 -target arm64-apple-macos26.0 Sources/Session.swift test/main.swift -o .build/tests
.build/tests
