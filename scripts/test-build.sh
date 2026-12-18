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
test ! -e .build/number.lock
cache=$(dirname "$(readlink .build/current)")
for key in CFBundleVersion InsomaniaBuildID; do
    for release in "$cache"/release.*; do
        plutil -extract "$key" raw "$release/Insomania.app/Contents/Info.plist"
    done > "$work/$key"
    test "$(sort -u "$work/$key" | wc -l)" -eq 2
done
echo "PASS parallel builds have distinct build numbers and IDs"
echo "PASS concurrent builders both published and verified their output"
plist=.build/Insomania.app/Contents/Info.plist
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "1.2.1"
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
# Exercise pruning using copies in the isolated cache.
for suffix in old00001 old00002; do
    ditto "$previous" "$cache/release.$suffix"
done
mkdir "$cache/release.unowned0"
swift scripts/publish.swift "$previous"
test -d "$cache/release.unowned0"
test "$(find "$cache" -name Info.plist | wc -l)" -eq 3
codesign --verify --strict .build/Insomania.app
echo "PASS pruning keeps three builds and leaves unrelated folders alone"
