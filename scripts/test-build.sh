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
TMPDIR="$work/tmp" ./scripts/build.sh
test -L .build/Insomania.app
ditto .build/Insomania.app "$work/Installed.app"
test ! -L "$work/Installed.app"
codesign --verify --strict "$work/Installed.app"
test ! -e .build/Insomania.app/stale
test -s .build/AppIcon.iconset/icon_256x256@2x.png
codesign --verify --strict .build/Insomania.app
echo "PASS signed rebuild replaces stale bundle and preserves screenshot assets"
