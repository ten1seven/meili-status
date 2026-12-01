#!/bin/zsh
# Builds a Release copy of MeiliStatus.app into dist/ and zips it for installing.
# Usage: scripts/package.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' MeiliStatus/Info.plist)
DERIVED=build/DerivedData
DIST=dist

command -v xcodegen >/dev/null || { echo "xcodegen is required: brew install xcodegen" >&2; exit 1; }

echo "Generating project…"
xcodegen generate >/dev/null

echo "Building Release…"
xcodebuild -project MeiliStatus.xcodeproj -scheme MeiliStatus -configuration Release \
  -derivedDataPath "$DERIVED" build 2>&1 | grep -E "error:|warning: .*sign|BUILD" || true

APP="$DERIVED/Build/Products/Release/MeiliStatus.app"
[[ -d "$APP" ]] || { echo "Build failed: $APP not found" >&2; exit 1; }

rm -rf "$DIST"
mkdir -p "$DIST"
cp -R "$APP" "$DIST/"
codesign --verify --deep --strict "$DIST/MeiliStatus.app"
ditto -c -k --keepParent "$DIST/MeiliStatus.app" "$DIST/MeiliStatus-$VERSION.zip"

echo
echo "Packaged:"
echo "  $DIST/MeiliStatus.app"
echo "  $DIST/MeiliStatus-$VERSION.zip"
codesign -dv "$DIST/MeiliStatus.app" 2>&1 | grep -E "^(Authority=Apple|Authority=Developer|TeamIdentifier)" | head -2
echo
echo "Install: drag dist/MeiliStatus.app into /Applications (needed for Launch at Login), then open it."
