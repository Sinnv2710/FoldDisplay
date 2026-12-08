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
Start the host, then open FoldDisplay on the phone:
```
mac/.build/release/fold-display
```
The virtual display is created when the phone connects, at the phone's own size, and rebuilds on rotation or fold.

## Host flags
`--wiggle` `--seconds N` `--no-adb` `--dump FILE` `--fps N` `--mbps N` `--width N` `--height N`

## Phone intent extras
- `--ei dec 0..5` decoder variant (default 5: Qualcomm OMX low-latency component with low-latency and picture-order keys; falls back to the plain decoder if the component is missing)
- `--ei panel 120` panel refresh rate
- `--ez hud false` hide the stats overlay

## Known limits
- 120 fps at native size does not keep up (encoder ~99 fps). Use 60 fps or a lower resolution.
- Touch input needs Accessibility permission for the terminal (not built yet).
- Not verified: held-frame test on a static screen with variant 5, long soak.
