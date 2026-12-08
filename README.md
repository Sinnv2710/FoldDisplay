# FoldDisplay

Use a Galaxy Z Fold as a wired second display for a Mac over USB-C, at about 22-38 ms end to end (60 fps, 2184x1968).

Pipeline: CGVirtualDisplay -> ScreenCaptureKit -> VideoToolbox H.264 -> TCP over `adb reverse` (port 27183) -> MediaCodec on the phone.

## Layout
- `mac/` Swift host: virtual display, capture, H.264 encode, TCP server
- `android/` Kotlin client: TCP client, MediaCodec decode, full-screen surface
- `spikes/` throwaway probes
- `docs/plan.html` research and phases

## Requirements
- macOS 14 or later, Xcode, Swift
- Android SDK platform-tools (`adb`), USB debugging on
- Screen Recording permission for the terminal or host app

## Build and run
Mac host:
```
cd mac && swift build -c release
```
Phone app:
```
cd android && sh ./gradlew :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```
Start the host. It sets up `adb reverse`, installs the phone app if missing (APK from `android/app/build/outputs/apk/debug/` or `FOLDDISPLAY_APK`), launches it, and shows a menu bar item:
```
mac/.build/release/fold-display
```
The virtual display is created when the phone connects, at the phone's own size, and rebuilds on rotation or fold.

## Why the phone says "Waiting for a Mac"
The phone cannot find the Mac by itself: the Mac host sets up `adb reverse` and opens the app. If you open the app by hand, the host must already be running (`mac/.build/release/fold-display`, or `--install-login` to start it with the Mac) and the cable plugged in. The phone app closes after 20 s without a Mac.

The phone shows the Mac name under the stats and a menu (the three dots, top right) with "Connected: <Mac> (USB)" and "Close FoldDisplay". The Mac menu bar item shows "Connected: <phone model> (USB)".

## Touch gestures (phone to Mac mouse)
- tap = click, quick second tap = double click, hold 0.5 s = right click
- one finger move = drag
- two fingers move together = scroll, with momentum after you lift
- two fingers spread or pinch = zoom (Ctrl+scroll: browsers, Preview, Maps)
- Scroll feels backwards? Start the host with `FD_SCROLL_SIGN=-1`.
- Needs Accessibility permission for the terminal or app that runs the host.

## Connection behaviour
- Cable out, host quit or phone app closed: the phone app closes by itself (no frozen picture) and the Mac removes the virtual display, so windows go back to your real screens.
- Plug the cable in again and the host sets up `adb reverse` and opens the app. A phone that stays plugged in is not relaunched when you close the app; use the menu bar item "Reconnect phone".

## Clipboard
Text copied on the Mac shows up on the phone's clipboard and the other way round (up to 64 KB, no echo loop). The phone side only sees copies while the app is in front. Turn it off with `--no-clipboard`.

## Start at login
```
mac/.build/release/fold-display --install-login
mac/.build/release/fold-display --uninstall-login
```
Screen Recording and Accessibility permissions belong to the app that launches the host; grant them again for the binary if macOS asks.

## Soak test
```
tools/soak.sh 5
```
Five minutes of moving pattern on the FoldDisplay screen only. Last run: e2e p50 21.7 ms at the start and the end, 0 drops, host memory 42 -> 31 MB, phone battery 34.3 -> 34.2 C.

## Pinned apps
Menu bar item "Edit pinned apps..." opens `~/.config/folddisplay/pins.txt`. One app name or bundle id per line (for example `Signal`). Their windows move to the Fold screen when the phone connects, once per window, so you can still drag one away.

## Host flags
`--no-menu` `--no-touch` `--no-hud` `--serial ID` `--wiggle` `--seconds N` `--no-adb` `--dump FILE` `--fps N` `--mbps N` `--width N` `--height N`

## Phone intent extras
- `--ei dec 0..5` decoder variant (default 5: Qualcomm OMX low-latency component with low-latency and picture-order keys; falls back to the plain decoder if the component is missing)
- `--ei panel 120` panel refresh rate
- `--ez hud false` hide the stats overlay

## End-to-end check (does not disturb your Mac)
```
tools/e2e.sh 12
```
Draws a pattern on the FoldDisplay screen only (no cursor warps, no touch injection, no focus change) and checks fps, e2e latency, drops, that every real frame shows in under 150 ms (the held-frame bug), and that the phone picture is not blank.

## Known limits
- 120 fps at native size does not keep up (encoder ~99 fps). Use 60 fps or a lower resolution.
- Gestures are unit-tested (`fold-display --selftest-touch`) but not yet tried by hand on the real screen (scroll direction, zoom feel).
- Pinned apps need Accessibility permission and were only unit-tested (rules), not on real windows.
- The Qualcomm decoder holds the newest frame, so the host re-sends the last picture 16 ms after the last real frame.
- Not built: HEVC, HiDPI mode list, bundled adb and a signed app (only needed to share it).
