#!/bin/sh
# Refreshes the pictures in docs/.
set -e
cd "$(dirname "$0")/.."
mkdir -p .build/shots docs
cp scripts/screenshots.swift .build/shots/main.swift
swiftc -swift-version 6 -target arm64-apple-macos26.0 Sources/Session.swift Sources/Aurora.swift Sources/Panel.swift Sources/CatIcon.swift .build/shots/main.swift -o .build/shots/run
.build/shots/run
./scripts/build.sh >/dev/null
cp ".build/AppIcon.iconset/icon_256x256@2x.png" docs/icon.png
