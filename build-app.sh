#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

swift build -c release

APP="$ROOT/dist/League Profile.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"
cp "$ROOT/.build/release/LeagueProfile" "$MACOS/LeagueProfile"
cp "$ROOT/LICENSE" "$RESOURCES/LICENSE"
cp "$ROOT/Packaging/Credits.rtf" "$RESOURCES/Credits.rtf"
mkdir -p "$RESOURCES/Chibi"
cp "$ROOT"/Packaging/Chibi/*.png "$RESOURCES/Chibi/"

swift "$ROOT/Packaging/generate-icon.swift" "$TMP/App.iconset"
iconutil -c icns "$TMP/App.iconset" -o "$RESOURCES/AppIcon.icns"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>LeagueProfile</string>
    <key>CFBundleIdentifier</key><string>dev.parzi.LeagueProfile</string>
    <key>CFBundleName</key><string>League Profile</string>
    <key>CFBundleDisplayName</key><string>League Profile</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © Parzi</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Created $APP"
