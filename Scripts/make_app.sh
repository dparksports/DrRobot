#!/bin/bash
# Assembles a double-clickable DrRobot.app from the SwiftUI package under App/.
# Requires Xcode (SwiftUI's macro plugin). Run by Scripts/ci.sh, or directly:
#   Scripts/make_app.sh        → dist/DrRobot.app
set -euo pipefail
cd "$(dirname "$0")/.."

echo "Building the app (release)…"
( cd App && swift build -c release --product DrRobotApp )

APP="dist/DrRobot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "App/.build/release/DrRobotApp" "$APP/Contents/MacOS/DrRobot"

if [ ! -f "Resources/AppIcon.icns" ]; then
  echo "Rendering icon…"
  swift Scripts/make_icon.swift
  iconutil -c icns "Resources/icon.iconset" -o "Resources/AppIcon.icns"
fi
cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Version lives in Sources/DrRobotCore/Version.swift — date-based, one source of truth.
VERSION=$(sed -n 's/.*public static let current = "\(.*\)".*/\1/p' Sources/DrRobotCore/Version.swift | head -1)
[ -n "$VERSION" ] || { echo "could not read version from Version.swift"; exit 1; }
echo "Bundling version $VERSION"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>              <string>Dr Robot</string>
	<key>CFBundleDisplayName</string>   	<string>Dr Robot</string>
	<key>CFBundleIdentifier</string>     <string>local.drrobot.app</string>
	<key>CFBundleVersion</key>           <string>$VERSION</string>
	<key>CFBundleShortVersionString</string><string>${VERSION%%.*}.$(echo "$VERSION" | cut -d. -f2-3)</string>
	<key>CFBundleExecutable</string>     <string>DrRobot</string>
	<key>CFBundlePackageType</string>    <string>APPL</string>
	<key>CFBundleDevelopmentRegion</string><string>en</string>
	<key>LSMinimumSystemVersion</string> <string>13.0</string>
	<key>LSApplicationCategoryType</string><string>public.app-category.utilities</string>
	<key>NSHighResolutionCapable</string> <true/>
	<key>CFBundleIconFile</key>          <string>AppIcon</string>
	<key>NSHumanReadableCopyright</string><string>Local-only Android device doctor. Use only on phones you own or are authorized to fix.</string>
</dict>
</plist>
PLIST

codesign --force --sign - --entitlements Scripts/DrRobot.entitlements "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "Built $APP — double-click to open (or: open dist/DrRobot.app)"
