#!/bin/sh
# Builds Insomania.app into .build/ and signs it for this Mac.
set -e
cd "$(dirname "$0")/.."
# Keep signing outside synced folders, which may attach Finder metadata.
# A synced Desktop can add FinderInfo even after verification. Keep the signed
# bundle in per-user build storage and link it at the usual path.
key=$(pwd -P | shasum -a 256 | cut -d ' ' -f 1)
CACHE="${TMPDIR%/}/local.insomania-$key"
mkdir -p "$CACHE"
WORK=$(mktemp -d "$CACHE/work.XXXXXXXX")
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Insomania.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK/AppIcon.iconset"
swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 Sources/*.swift -o "$APP/Contents/MacOS/Insomania"
swift scripts/make-icon.swift "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.insomania</string>
  <key>CFBundleName</key><string>Insomania</string>
  <key>CFBundleExecutable</key><string>Insomania</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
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
mkdir -p .build
rm -rf "$CACHE/Insomania.app" .build/Insomania.app .build/AppIcon.iconset
mv "$APP" "$CACHE/Insomania.app"
ln -s "$CACHE/Insomania.app" .build/Insomania.app
ditto --noextattr "$WORK/AppIcon.iconset" .build/AppIcon.iconset
codesign --verify --strict .build/Insomania.app
echo "Built .build/Insomania.app"
