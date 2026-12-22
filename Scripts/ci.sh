#!/bin/bash
# Local CI: build, selftest, assemble release artifacts — the CLI zip and the app zip.
#
# The SwiftUI app builds with the bare Command Line Tools; no Xcode detection.
# If the app build ever fails, the CLI is still released and the failure is loud.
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

echo "== release build (CLI) =="
swift build -c release --product DrRobot

STAGE="dist/DrRobot-${VERSION}-cli"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp ".build/release/DrRobot" "$STAGE/DrRobot"
chmod +x "$STAGE/DrRobot"
codesign --force --sign - "$STAGE/DrRobot" 2>/dev/null || true
cat > "$STAGE/README.txt" <<EOF
Dr Robot ${VERSION} — Android device doctor and file check for this Mac, CLI (macOS, Apple Silicon)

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

Files on this Mac (no phone needed — not an antivirus, nothing is uploaded;
in DrRobot.app this is the "Mac files" screen):
  ./DrRobot files --consent                # Downloads, Documents, Desktop + what starts automatically
  ./DrRobot files --quarantine <id>        # move one flagged file out of the way; --restore <id> puts it back
  ./DrRobot quarantine                     # what is in quarantine, and how to put it back

Everything stays on this Mac; nothing is uploaded. By default Dr Robot only
reads. It changes a phone only after you allow it, moves a file only when you
name that file, and explains every change. Use it on phones you own or have
been asked to fix.
EOF
CLI_ART="dist/DrRobot-${VERSION}-cli-macos-arm64.zip"
rm -f "$CLI_ART"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$CLI_ART"
rm -rf "$STAGE"
ls -lah "$CLI_ART"
echo "CLI artifact ready: $CLI_ART"

echo "== release build (app) + bundle =="
if swift build -c release --product DrRobotApp && Scripts/make_app.sh; then
  APP_ART="dist/DrRobot-${VERSION}-macOS-arm64.zip"
  rm -f "$APP_ART"
  ditto -c -k --sequesterRsrc --keepParent "dist/DrRobot.app" "$APP_ART"
  ls -lah "$APP_ART"
  echo "App artifact ready: $APP_ART"
else
  echo "WARNING: the app build failed — this release ships the CLI only."
fi

echo
echo "Dr Robot $VERSION — CI complete"
