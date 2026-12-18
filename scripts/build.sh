#!/bin/sh
# Builds Insomania.app into .build/ and signs it for this Mac.
set -e
cd "$(dirname "$0")/.."
# Keep signing outside synced folders, which may attach Finder metadata.
# A synced Desktop can add FinderInfo even after verification. Keep the signed
# bundle in per-user build storage and link it at the usual path.
key=$(pwd -P | shasum -a 256 | cut -d ' ' -f 1)
tmp=${TMPDIR:-/private/tmp}
CACHE="${tmp%/}/local.insomania-$key"
mkdir -p "$CACHE"
WORK=$(mktemp -d "$CACHE/work.XXXXXXXX")
trap 'rm -rf "$WORK"' EXIT
VERSION=1.2.1
BUILD_ID=$(uuidgen)
# Two parallel builds can start within one second. Allocate the numeric build
# under a short lock, separately from the longer publication step.
mkdir -p .build
attempts=0
until /usr/bin/shlock -p "$$" -f .build/number.lock; do
    attempts=$((attempts + 1))
    [ "$attempts" -lt 100 ] || exit 1
    sleep 0.1
done
trap 'rm -f .build/number.lock; rm -rf "$WORK"' EXIT
BUILD=$(date -u +%s)
previous=$(cat .build/last-build 2>/dev/null || echo 0)
case "$previous" in ''|*[!0-9]*) previous=0 ;; esac
if [ "$previous" -ge "$BUILD" ]; then BUILD=$((previous + 1)); fi
echo "$BUILD" > .build/last-build.tmp
mv .build/last-build.tmp .build/last-build
rm -f .build/number.lock
trap 'rm -rf "$WORK"' EXIT
SOURCE=$(shasum -a 256 Sources/*.swift scripts/build.sh scripts/make-icon.swift scripts/publish.swift | shasum -a 256 | cut -c1-12)
APP="$WORK/Insomania.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK/AppIcon.iconset"
swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 Sources/*.swift -o "$APP/Contents/MacOS/Insomania"
swift scripts/make-icon.swift "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.insomania</string>
  <key>CFBundleName</key><string>Insomania</string>
  <key>CFBundleExecutable</key><string>Insomania</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>InsomaniaBuildID</key><string>$BUILD_ID</string>
  <key>InsomaniaSource</key><string>$SOURCE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --options runtime --sign - "$APP"
codesign --verify --strict "$APP"
# Only the publication step shares paths. shlock also recovers abandoned PID locks.
mkdir -p .build
attempts=0
until /usr/bin/shlock -p "$$" -f .build/publish.lock; do
    attempts=$((attempts + 1))
    if [ "$attempts" -ge 300 ]; then
        echo "Timed out waiting for another build to finish" >&2
        exit 1
    fi
    sleep 0.1
done
trap 'rm -f .build/publish.lock; rm -rf "$WORK"' EXIT
# Keep the published directory outside the cleanup trap, even on interruption.
generation="$CACHE/release.${WORK##*.}"
mv "$WORK" "$generation"
swift scripts/publish.swift "$generation"
codesign --verify --strict .build/Insomania.app
echo "Built .build/Insomania.app $VERSION ($BUILD, $SOURCE, $BUILD_ID)"
