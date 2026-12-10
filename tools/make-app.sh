#!/bin/bash
# Builds dist/FoldDisplay.app: menu bar app with the icon, the host binary and the phone APK inside.
# usage: tools/make-app.sh   (then: open dist/FoldDisplay.app, or drag it to /Applications)
set -e
H="$(cd "$(dirname "$0")/.." && pwd)"; A="$H/dist/FoldDisplay.app"
VERSION="$(tr -d ' \n' < "$H/VERSION")"
ADB="$(readlink -f "$(command -v adb || echo /opt/homebrew/bin/adb)")"   # Google's adb, bundled so a Mac without Android tools works
(cd "$H/mac" && swift build -c release 2>&1 | tail -1)

# build_app DIR WITH_APK: the menu bar app bundle, signed with a stable identity so macOS keeps the Screen Recording / Accessibility grants across rebuilds.
build_app() {
  local A="$1"
  rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
  cp "$H/mac/.build/release/fold-display" "$A/Contents/MacOS/fold-display"
  cp "$H/assets/AppIcon.icns" "$A/Contents/Resources/AppIcon.icns"
  [ -x "$ADB" ] && cp "$ADB" "$A/Contents/Resources/adb"
  [ "$2" = apk ] && cp "$H/android/app/build/outputs/apk/debug/app-debug.apk" "$A/Contents/Resources/FoldDisplay.apk"
  cat > "$A/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>FoldDisplay</string>
<key>CFBundleDisplayName</key><string>FoldDisplay</string>
<key>CFBundleIdentifier</key><string>app.folddisplay.host</string>
<key>CFBundleExecutable</key><string>fold-display</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>FoldDisplay answers the phone when it asks to start the second display.</string>
<key>NSBonjourServices</key><array><string>_folddisplay._tcp</string></array>
</dict></plist>
PL
  codesign --force --deep --sign - -r='designated => identifier "app.folddisplay.host"' "$A" 2>&1 | tail -1
}

# 1) The Mac app without the phone APK, zipped into the phone app: the phone can send it to a Mac that has none (Share button).
LITE="$H/.scratch/lite/FoldDisplay.app"; mkdir -p "$H/.scratch/lite" "$H/android/app/src/main/assets"
build_app "$LITE" none
(cd "$H/.scratch/lite" && rm -f FoldDisplay-mac.zip && ditto -c -k --keepParent FoldDisplay.app FoldDisplay-mac.zip)
cp "$H/.scratch/lite/FoldDisplay-mac.zip" "$H/android/app/src/main/assets/FoldDisplay-mac.zip"
# 2) The phone APK, now carrying that zip.
(cd "$H/android" && sh ./gradlew :app:assembleDebug -q)
# 3) The full Mac app, carrying the APK.
build_app "$A" apk
echo "built $A"
