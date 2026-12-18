#!/bin/sh
# Build against a stale bundle with Finder metadata without touching the user's build.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d /private/tmp/insomania-build-test.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
cp -R Sources scripts "$work/"
cd "$work"
mkdir -p .build/Insomania.app
touch .build/Insomania.app/stale
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 .build/Insomania.app
mkdir "$work/tmp"
export TMPDIR="$work/tmp"
./scripts/build.sh &
first=$!
./scripts/build.sh &
second=$!
wait "$first"
wait "$second"
test ! -e .build/publish.lock
echo "PASS concurrent builders both published and verified their output"
plist=.build/Insomania.app/Contents/Info.plist
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "1.2.0"
test "$(plutil -extract CFBundleVersion raw "$plist")" -gt 1
sourceID=$(shasum -a 256 Sources/*.swift scripts/build.sh scripts/make-icon.swift scripts/publish.swift | shasum -a 256 | cut -c1-12)
test "$(plutil -extract InsomaniaSource raw "$plist")" = "$sourceID"
echo "PASS release version, build number and source fingerprint"
test -L .build/Insomania.app
ditto .build/Insomania.app "$work/Installed.app"
test ! -L "$work/Installed.app"
codesign --verify --strict "$work/Installed.app"
test ! -e .build/Insomania.app/stale
test -s .build/AppIcon.iconset/icon_256x256@2x.png
codesign --verify --strict .build/Insomania.app
echo "PASS signed rebuild replaces stale bundle and preserves screenshot assets"
previous=$(readlink .build/current)
mkdir "$work/unfinished"
if swift scripts/publish.swift "$work/unfinished" 2>/dev/null; then
    echo "FAIL incomplete build replaced the signed output" >&2
    exit 1
fi
test "$(readlink .build/current)" = "$previous"
codesign --verify --strict .build/Insomania.app
echo "PASS incomplete generation leaves the previous signed app intact"
