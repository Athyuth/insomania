#!/bin/sh
# Runs the session tests. Nothing is locked or put to sleep.
set -e
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 6 -target arm64-apple-macos26.0 Sources/Session.swift Sources/Aurora.swift Sources/Panel.swift Sources/CatIcon.swift test/Boundaries.swift test/Fake.swift test/Matrix.swift test/Interruptions.swift test/main.swift -o .build/tests
.build/tests
if .build/tests --simulate-failure > /dev/null; then
    echo "FAIL test runner returned success for a failed check" >&2
    exit 1
elif [ "$?" -ne 1 ]; then
    echo "FAIL unexpected test runner exit status" >&2
    exit 1
fi
echo "PASS failed checks return exit status 1"
