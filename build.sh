#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
A="build/Phone Mirror.app/Contents"
mkdir -p "$A/MacOS"
mkdir -p .build/helper .build/obj
[ -x .build/helper/fastinput-helper ] || ./TouchHelper/build.sh "$PWD/.build/helper"
for f in AQNativeMirrorSession AQNativeMirrorTuning; do
    clang -O2 -fobjc-arc -fblocks -mmacosx-version-min=15.0 -ISources/MirrorStream/include -c Sources/MirrorStream/$f.m -o .build/obj/$f.o
done
swiftc -O -import-objc-header Sources/Bridging.h -swift-version 5 -target arm64-apple-macos15 Sources/*.swift .build/obj/*.o -o "$A/MacOS/PhoneMirror"
cp .build/helper/fastinput-helper "$A/MacOS/"
cat > "$A/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.leonwwest.phone-mirror</string>
<key>CFBundleName</key><string>Phone Mirror</string>
<key>CFBundleExecutable</key><string>PhoneMirror</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSCameraUsageDescription</key><string>Zeigt den Bildschirm deines per USB angeschlossenen iPhones.</string>
</dict></plist>
P
codesign --force --sign - "$A/MacOS/fastinput-helper"
codesign --force --sign - "build/Phone Mirror.app"
echo "fertig: build/Phone Mirror.app"
