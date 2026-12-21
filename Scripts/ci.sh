#!/bin/bash
# Local CI: build, selftest, assemble release artifacts.
#
# With Xcode: also the native app bundle (dist/DrRobot-<ver>-macOS-arm64.zip).
# Without Xcode: the CLI zip only — the SwiftUI GUI's macro plugin ships only
# with Xcode (see App/Package.swift). Capability is detected by looking for that
# plugin, not by guessing at an Xcode path.
#
# Run: Scripts/ci.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Version lives in Sources/DrRobotCore/Version.swift (date-based, single source of truth).
VERSION=$(sed -n 's/.*public static let current = "\(.*\)".*/\1/p' Sources/DrRobotCore/Version.swift | head -1)
[ -n "$VERSION" ] || { echo "could not read version from Version.swift"; exit 1; }

APP_CAPABLE=false
CANDIDATES=("/Applications/Xcode.app/Contents/Developer"
            "/Applications/Xcode-beta.app/Contents/Developer"
            "$HOME/Applications/Xcode.app/Contents/Developer"
            "${DEVELOPER_DIR:-}")
for d in "${CANDIDATES[@]}"; do
  [ -n "$d" ] && [ -d "$d" ] || continue
  if [ -n "$(find "$d" -maxdepth 9 -iname 'SwiftUIMacros*' -print -quit 2>/dev/null)" ]; then
    export DEVELOPER_DIR="$d"
    APP_CAPABLE=true
    break
  fi
done

mkdir -p dist

echo "== debug build (CLI) + selftest =="
swift build --product DrRobot
.build/debug/DrRobot selftest

echo "== release build (CLI) =="
swift build -c release --product DrRobot

STAGE="dist/DrRobot-${VERSION}-cli"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp ".build/release/DrRobot" "$STAGE/DrRobot"
chmod +x "$STAGE/DrRobot"
codesign --force --sign - "$STAGE/DrRobot" 2>/dev/null || true
cat > "$STAGE/README.txt" <<EOF
Dr Robot ${VERSION} — Android device doctor, CLI (macOS, Apple Silicon)

Install:
  mkdir -p ~/bin && cp DrRobot ~/bin/ && chmod +x ~/bin/DrRobot
  (add ~/bin to PATH if needed)

Dr Robot talks to phones through Google's adb, which is not bundled:
  download https://developer.android.com/tools/releases/platform-tools
  and unzip it so that ~/Android/platform-tools/adb exists.

Quick start:
  ./DrRobot help                          # every command and option
  ./DrRobot devices                       # is a phone connected?
  ./DrRobot checkup --consent             # read the phone; write a report
  ./DrRobot fix                           # review the plan (changes nothing)
  ./DrRobot fix --apply --consent         # run the Recommended plan
  ./DrRobot fix --mode aggressive         # the bolder plan, as a dry run
  ./DrRobot debloat                       # preloaded apps to turn off
  ./DrRobot malware · issues · report     # the other views

Everything stays on this Mac; nothing is uploaded. By default Dr Robot only
reads. It changes a phone only after you allow it, and explains every change.
Use it on phones you own or have been asked to fix.
EOF
CLI_ART="dist/DrRobot-${VERSION}-cli-macos-arm64.zip"
rm -f "$CLI_ART"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$CLI_ART"
rm -rf "$STAGE"
ls -lah "$CLI_ART"
echo "CLI artifact ready: $CLI_ART"

if $APP_CAPABLE; then
  echo "== Xcode found — building the native app =="
  Scripts/make_app.sh
  APP_ART="dist/DrRobot-${VERSION}-macOS-arm64.zip"
  rm -f "$APP_ART"
  ditto -c -k --sequesterRsrc --keepParent "dist/DrRobot.app" "$APP_ART"
  ls -lah "$APP_ART"
  echo "App artifact ready: $APP_ART"
else
  echo "== no Xcode (no SwiftUI macro plugin) — CLI-only release =="
  echo "   The native GUI under App/ needs Xcode to build."
fi

echo
echo "Dr Robot $VERSION — CI complete"
