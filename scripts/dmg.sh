#!/usr/bin/env bash
# Builds build/BambuController.dmg: the app plus an Applications shortcut to drag it onto.
set -euo pipefail

cd "$(dirname "$0")/.."

scripts/bundle.sh
rm -rf build/dmg build/BambuController.dmg
mkdir -p build/dmg
cp -R build/BambuController.app build/dmg/
ln -s /Applications build/dmg/Applications
cp Resources/AppIcon.icns build/dmg/.VolumeIcon.icns

# writable image first so the volume can be flagged to use the custom icon, then compress
hdiutil create -volname "Bambu Controller" -srcfolder build/dmg -format UDRW -ov build/rw.dmg
MNT=$(hdiutil attach -nobrowse build/rw.dmg | tail -1 | cut -f3)
xcrun SetFile -a C "$MNT"
hdiutil detach -quiet "$MNT"
hdiutil convert build/rw.dmg -format UDZO -o build/BambuController.dmg
rm build/rw.dmg
