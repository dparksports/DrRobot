#!/bin/bash
# Assembles a double-clickable DrRobot.app from the root SwiftPM package.
# The app builds with the bare Command Line Tools — no Xcode needed (see
# Sources/DrRobotApp/PlainState.swift for why). Run by Scripts/ci.sh, or directly:
#   Scripts/make_app.sh        → dist/DrRobot.app
set -euo pipefail
cd "$(dirname "$0")/.."

echo "Building the app (release)…"
swift build -c release --product DrRobotApp

APP="dist/DrRobot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/DrRobotApp" "$APP/Contents/MacOS/DrRobot"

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
	<key>CFBundleDisplayName</key>      <string>Dr Robot</string>
	<key>CFBundleIdentifier</key>        <string>local.drrobot.app</string>
	<key>CFBundleVersion</key>           <string>$VERSION</string>
	<key>CFBundleShortVersionString</key><string>${VERSION%%.*}.$(echo "$VERSION" | cut -d. -f2-3)</string>
	<key>CFBundleExecutable</key>        <string>DrRobot</string>
	<key>CFBundlePackageType</key>       <string>APPL</string>
	<key>CFBundleDevelopmentRegion</key> <string>en</string>
	<key>LSMinimumSystemVersion</key>    <string>13.0</string>
	<key>LSApplicationCategoryType</key> <string>public.app-category.utilities</string>
	<key>NSHighResolutionCapable</key>   <true/>
	<key>CFBundleIconFile</key>          <string>AppIcon</string>
	<key>NSHumanReadableCopyright</key><string>Local-only Android device doctor. Use only on phones you own or are authorized to fix.</string>
</dict>
</plist>
PLIST

codesign --force --sign - --entitlements Scripts/DrRobot.entitlements "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "Built $APP — double-click to open (or: open dist/DrRobot.app)"
