#!/bin/bash
# Builds Folio for Apple silicon and Intel Macs and packs it into build/Folio.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodebuild build -quiet -project Folio.xcodeproj -scheme Folio -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build \
  CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}"

app=build/Build/Products/Release/Folio.app
codesign --verify --strict --verbose=2 "$app"
lipo "$app/Contents/MacOS/Folio" -verify_arch arm64 x86_64

rm -rf build/dmg build/Folio.dmg
mkdir -p build/dmg
ditto "$app" build/dmg/Folio.app
ln -s /Applications build/dmg/Applications

# The system sometimes still holds on to the folder for a moment.
for attempt in 1 2 3 4 5; do
  hdiutil create -volname Folio -srcfolder build/dmg -format UDZO -ov build/Folio.dmg && break
  [ "$attempt" = 5 ] && exit 1
  sleep 5
done
hdiutil verify build/Folio.dmg
