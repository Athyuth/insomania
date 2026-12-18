#!/bin/sh
# Test just our own AppKit window and status button, using simulated system calls.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 \
    Sources/Session.swift Sources/MenuBar.swift Sources/CatIcon.swift Sources/Aurora.swift Sources/Panel.swift \
    test/Fake.swift test/UI.swift -o .build/ui-tests
.build/ui-tests
