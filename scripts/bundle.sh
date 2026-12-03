#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# universal binary so the app also runs on Intel Macs
ARCH="--arch arm64 --arch x86_64"
swift build -c release $ARCH --product BambuController
BIN=$(swift build -c release $ARCH --show-bin-path)

rm -rf build/BambuController.app
mkdir -p build/BambuController.app/Contents/MacOS
cp "$BIN/BambuController" build/BambuController.app/Contents/MacOS/
mkdir -p build/BambuController.app/Contents/Resources
cp Resources/AppIcon.icns build/BambuController.app/Contents/Resources/

cat > build/BambuController.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.maestro3517.bambu-controller</string>
    <key>CFBundleName</key><string>Bambu Controller</string>
    <key>CFBundleExecutable</key><string>BambuController</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
PLIST

codesign --force --sign - build/BambuController.app

mkdir -p ~/Applications
rm -rf ~/Applications/BambuController.app
cp -R build/BambuController.app ~/Applications/
