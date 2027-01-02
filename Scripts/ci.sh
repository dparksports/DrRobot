#!/bin/bash
# Local CI: build, selftest, assemble the release artifact — the app zip.
#
# The CLI is deliberately NOT released as a download: the people Dr Robot is
# for are non-technical, and a second zip on the Releases page only confuses
# the moment they arrive to download the app. The CLI still exists for the
# people who build from source (the README's collapsed section documents it).
#
# The SwiftUI app builds with the bare Command Line Tools; no Xcode detection.
# If the app build fails, CI fails loudly — there is nothing else to release.
#
# Run: Scripts/ci.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Version lives in Sources/DrRobotCore/Version.swift (date-based, single source of truth).
VERSION=$(sed -n 's/.*public static let current = "\(.*\)".*/\1/p' Sources/DrRobotCore/Version.swift | head -1)
[ -n "$VERSION" ] || { echo "could not read version from Version.swift"; exit 1; }

# Guard the no-Xcode build: a bare @State resolves to a macro whose plugin ships
# only with Xcode. @PlainState (Sources/DrRobotApp/PlainState.swift) is the way.
if grep -rE '@State([^A-Za-z]|$)' Sources/DrRobotApp --include='*.swift' | grep -v 'PlainState.swift'; then
  echo "ERROR: bare @State in DrRobotApp — use @PlainState so the app builds without Xcode."
  exit 1
fi

mkdir -p dist

echo "== debug build (CLI) + selftest =="
swift build --product DrRobot
# The selftest is hermetic by design (temporary folders only). Pointing its home folder at a
# throwaway directory is the second lock: a regressing test still cannot reach a real Downloads.
# CFFIXED_USER_HOME is what NSHomeDirectory() follows on macOS; HOME alone is not enough.
FAKE_HOME=$(mktemp -d)
trap 'rm -rf "$FAKE_HOME"' EXIT
HOME="$FAKE_HOME" CFFIXED_USER_HOME="$FAKE_HOME" .build/debug/DrRobot selftest

echo "== release build (app) + bundle =="
if swift build -c release --product DrRobotApp && Scripts/make_app.sh; then
  APP_ART="dist/DrRobot-${VERSION}-macOS-arm64.zip"
  rm -f "$APP_ART"
  ditto -c -k --sequesterRsrc --keepParent "dist/DrRobot.app" "$APP_ART"
  ls -lah "$APP_ART"
  echo "App artifact ready: $APP_ART"
else
  echo "ERROR: the app build failed — with no CLI downloads, there is nothing to release."
  exit 1
fi

echo
echo "Dr Robot $VERSION — CI complete"
