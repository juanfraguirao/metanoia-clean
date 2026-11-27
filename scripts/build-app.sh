#!/bin/bash
# Builds "Metanoia Clean.app" and a DMG. Usage: [RUN_TESTS=1] scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Optional gate: RUN_TESTS=1 scripts/build-app.sh runs the release test suite first.
if [ "${RUN_TESTS:-0}" = "1" ]; then
    echo "==> Running tests (release)"
    swift test -c release
fi

# Single source of truth: AppConfig.version
VERSION="$(sed -nE 's/.*static let version = "([^"]+)".*/\1/p' Sources/MetanoiaClean/Core/AppConfig.swift | head -1)"
[ -n "$VERSION" ] || { echo "Could not read version from AppConfig.swift"; exit 1; }
APP_NAME="Metanoia Clean"
BUNDLE_ID="com.studiometanoia.clean"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
DMG="$BUILD_DIR/MetanoiaClean-$VERSION.dmg"

echo "==> Building (universal arm64 + x86_64)"
if swift build -c release --arch arm64 --arch x86_64; then
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
    echo "NOTE: universal build failed; falling back to the native architecture."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)"
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH/MetanoiaClean" "$APP/Contents/MacOS/MetanoiaClean"
# SwiftPM resource bundle(s), so Bundle.module resolves inside the app
for b in "$BIN_PATH"/*.bundle; do
    [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"
done

echo "==> Building AppIcon.icns"
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z $s $s assets/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) assets/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Compile the asset catalog (Metanoia purple as the app accent color).
xcrun actool assets/Assets.xcassets --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --accent-color AccentColor --output-partial-info-plist /dev/null >/dev/null
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MetanoiaClean</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSAccentColorName</key><string>AccentColor</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>es</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSAppleEventsUsageDescription</key><string>Metanoia Clean asks for administrator rights only to run maintenance tasks you choose.</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 Studio Metanoia · MIT License</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing"
# Sign with a stable identity when available so macOS keeps permissions
# (Full Disk Access) across rebuilds. Override with SIGN_IDENTITY=...; falls back to ad-hoc.
SIGN_IDENTITY="${SIGN_IDENTITY:-Metanoia Clean Local Signing}"
if security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1 && \
   codesign --force --deep -s "$SIGN_IDENTITY" "$APP" 2>/dev/null; then
  echo "Signed with: $SIGN_IDENTITY"
else
  codesign --force --deep -s - "$APP"
  echo "Signed ad-hoc (permissions reset on each rebuild)"
fi

echo "==> Creating $DMG"
STAGE="$BUILD_DIR/dmg-stage"
rm -rf "$STAGE" "$DMG"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

echo "Done:"
echo "  $APP"
echo "  $DMG"
