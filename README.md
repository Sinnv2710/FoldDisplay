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

## Install as an app
```
tools/make-app.sh
open dist/FoldDisplay.app
```
Builds `dist/FoldDisplay.app` (menu bar app with the icon; the phone APK is inside and gets installed on the Fold when missing). Drag it to /Applications if you like. Screen Recording and Accessibility permissions then belong to FoldDisplay itself instead of your terminal. `adb` still comes from Homebrew or the Android SDK.

## Permissions
macOS does not let any app turn on Screen Recording or Accessibility by itself (only you, or your company's MDM profile, can). FoldDisplay does the rest:
- On first launch it shows the system prompt and opens the popover with a **Permissions** card: a Grant button per permission that opens the exact Settings page, and a tick once it is allowed (checked every second).
- Screen Recording only works after a restart; the card then shows a Restart button.
- If you press Connect on the phone before it is allowed, the phone says so in red under the button.
- `tools/make-app.sh` signs the app with a fixed requirement (the bundle id), so the grants should survive rebuilds. This is not verified yet: if macOS asks again after a rebuild, tell me.
- For a team: an MDM profile (PPPC) can pre-approve both permissions for `app.folddisplay.host`.

## Menu bar popover
Click the icon in the menu bar: status and live latency graph, switches for Clipboard sync, Touch input and Start at login (saved in `~/.config/folddisplay/settings.json`), the apps pinned to the Fold (click one to remove it, "+ add" lists the open apps), Open on phone, Quit. The icon is outlined while idle and filled while streaming.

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
Start the host. It sets up `adb reverse`, installs the phone app if missing (APK from `android/app/build/outputs/apk/debug/` or `FOLDDISPLAY_APK`) and shows a menu bar item:
```
mac/.build/release/fold-display
```
The virtual display is created when the phone connects, at the phone's own size, and rebuilds on rotation or fold.

## How to connect
1. Keep the host running on the Mac (menu bar item). Easiest: `mac/.build/release/fold-display --install-login`.
2. Plug the phone in. The host prepares `adb reverse` and installs the app if it is missing.
3. Open FoldDisplay on the phone. It shows "Found <Mac name> (USB)" and a **Connect display** button.
4. Press it. The Mac creates the display and streams. The three-dot menu (top right) has "Disconnect display" and "Close FoldDisplay".

If the phone says "No FoldDisplay host found", the host is not running or the cable is out; the screen finds the host by itself once it is back.

Start from the Mac instead: menu bar item "Open on phone", or run the host with `--launch` (opens the phone app and connects at once, also when the phone is plugged in later).

## Touch gestures (phone to Mac mouse)
- tap = click, quick second tap = double click, hold 0.5 s = right click
- one finger move = drag
- two fingers move together = scroll, with momentum after you lift
- two fingers spread or pinch = zoom (Ctrl+scroll: browsers, Preview, Maps)
- Scroll feels backwards? Start the host with `FD_SCROLL_SIGN=-1`.
- Needs Accessibility permission for the terminal or app that runs the host.

## Connection behaviour
- Cable out, host quit or phone app closed: the phone app closes by itself (no frozen picture) and the Mac removes the virtual display, so windows go back to your real screens.
- Plug the cable in again and the host sets up `adb reverse` again (with `--launch` it also opens the app). A phone that stays plugged in is not relaunched when you close the app; use the menu bar item "Open on phone".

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

## Refresh rate and resolution

Open the menu bar popover while the phone is connected. **Refresh rate** offers 30, 60, 90 and 120 Hz (up to what the phone reports). **Resolution** lists the phone's size at 100, 85, 75, 66 and 50 percent, so the picture keeps the phone's shape. A change rebuilds the display in about a second and the choice is remembered in `~/.config/folddisplay/display.json`. `--fps N` still overrides the rate for one run.

Measured on the Fold 7 with a busy screen: 120 Hz at 2184x1968 reaches about 100 fps with 14 to 24 ms encode time. At 75 percent it holds about 100 fps with 7 ms encode time, so pick 75 percent if 120 Hz feels uneven at full size.

## Codec and quality (measured on the Fold 7)

- **Quality** in the popover sets the video bitrate (Standard 25, High 50, Max 100 Mbps). On a wired link it does not change latency; it only helps fast-changing detail.
- **HEVC** is built in (`FD_CODEC=hevc`, phone decodes it too) but is slower here: encode p50 40 to 50 ms and e2e about 55 ms at 120 Hz, against 13 ms and 22 ms for H.264. H.264 stays the default.
- `FD_LLRC=0` turns off VideoToolbox low-latency rate control. With it off, fps rose from ~93 to ~100 at 120 Hz with the same latency, so it stays on for steadier bitrate.

## A Mac that does not have FoldDisplay yet

- After about 10 seconds without a Mac, the phone shows "No Mac found yet" with three steps and a **Send the Mac app** button. It sends `FoldDisplay-mac.zip` (kept inside the phone app) through the Android share sheet.
- On the Mac: unzip, move FoldDisplay to Applications, right-click and Open once (the build is not notarized). Allow Screen Recording and Accessibility from the popover that opens by itself.
- `adb` is inside the app, so the Mac needs no Android tools. The phone only needs USB debugging on and the "Allow USB debugging" prompt accepted; the popover says when that prompt is waiting.
- First run turns on start at login. From the next login the app also asks launchd to start it when a Samsung phone is plugged in (USB vendor 0x04E8), even if it was quit. The launchd registration is verified; a real plug-in start is not yet.
- `tools/make-app.sh` builds in this order: lite Mac app, zip, phone APK with the zip, full Mac app with the APK.

## Releases

- `VERSION` holds the one version for the Mac app and the phone app (the Android versionCode is major*10000 + minor*100 + patch, so minor and patch stay below 100).
- One workflow, `.github/workflows/ci.yml`. On every push and pull request it builds the Mac host, runs `--selftest-touch`, builds the phone app and the full app bundle.
- **Release**: GitHub, Actions, ci, Run workflow, on main. Choose `patch`, `minor` or `major`, or type an exact version (empty only builds). After the same build passes it bumps `VERSION`, commits `Release vX.Y.Z` to main, tags it and publishes a GitHub release with `FoldDisplay-mac-vX.Y.Z.zip`, `FoldDisplay-phone-vX.Y.Z.apk` and `SHA256SUMS.txt`.
- Not notarized: the Mac app opens after a right-click and Open. The phone APK is signed with the debug key.
