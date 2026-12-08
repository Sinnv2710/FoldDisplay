#!/bin/bash
# Builds dist/FoldDisplay.app: menu bar app with the icon, the host binary and the phone APK inside.
# usage: tools/make-app.sh   (then: open dist/FoldDisplay.app, or drag it to /Applications)
set -e
H="$(cd "$(dirname "$0")/.." && pwd)"; A="$H/dist/FoldDisplay.app"
(cd "$H/mac" && swift build -c release 2>&1 | tail -1)
(cd "$H/android" && sh ./gradlew :app:assembleDebug -q)
rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp "$H/mac/.build/release/fold-display" "$A/Contents/MacOS/fold-display"
cp "$H/assets/AppIcon.icns" "$A/Contents/Resources/AppIcon.icns"
cp "$H/android/app/build/outputs/apk/debug/app-debug.apk" "$A/Contents/Resources/FoldDisplay.apk"
cat > "$A/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>FoldDisplay</string>
<key>CFBundleDisplayName</key><string>FoldDisplay</string>
<key>CFBundleIdentifier</key><string>app.folddisplay.host</string>
<key>CFBundleExecutable</key><string>fold-display</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
# Stable identity: the requirement names the bundle id, so macOS keeps the Screen Recording / Accessibility grants across rebuilds.
codesign --force --deep --sign - -r='designated => identifier "app.folddisplay.host"' "$A" 2>&1 | tail -1
echo "built $A"
