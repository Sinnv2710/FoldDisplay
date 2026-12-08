import Foundation
import CoreMedia
import CoreVideo

var dupUs = Set<Int64>(); var traceUs = [Int64: Double]()
/// One streaming session at a fixed size: virtual display -> capture -> encoder. Rebuilt when the phone size changes.
final class Pipeline {
    let width: Int, height: Int, fps: Int, hevc: Bool
    let vd: VirtualDisplay
    let encoder: Encoder
    let capture: Capture
    let input: Input
    private let lock = NSLock()
    private var lastPB: CVPixelBuffer?
    private var lastKeyAt = Date.distantPast
    private var keyOnFirst = true
    private var lastFrameAt = 0.0, ema = 0.016   // recent gap between captured frames, so the idle push waits out a busy stream
    private var gen = 0   // bumps on every captured frame; the idle push only fires if nothing newer arrived

    init?(width: Int, height: Int, fps: Int, bitrate: Int, hevc: Bool = false,
          onCapture: @escaping () -> Void, onEncoded: @escaping (Data, Bool, Int64, Double) -> Void) {
        self.width = width; self.height = height; self.fps = fps; self.hevc = hevc
        guard let vd = VirtualDisplay(width: width, height: height, fps: fps),
              let enc = Encoder(width: width, height: height, fps: fps, bitrate: bitrate, hevc: hevc) else { return nil }
        self.vd = vd; self.encoder = enc
        self.capture = Capture(displayID: vd.id, width: width, height: height, fps: fps)
        self.input = Input(displayID: vd.id)
        enc.onFrame = onEncoded
        capture.onFrame = { [unowned self] pb, pts in
            onCapture()
            self.lock.lock(); self.lastPB = pb; let first = self.keyOnFirst; self.keyOnFirst = false; self.lock.unlock()
            // captureUs = the moment the frame reaches us (SCK's own timestamp is slightly ahead of the host clock).
            self.encoder.encode(pb, pts: pts, captureUs: hostUs(), forceKey: first)
            self.pushWhenIdle()
        }
    }

    func start() async throws { try await capture.start() }

    func stop() async {
        await capture.stop()
        encoder.invalidate()
    }

    /// Key frame on demand, also when the screen is static (re-encodes the last captured frame).
    func forceKey() {
        lock.lock(); let pb = lastPB; let ok = Date().timeIntervalSince(lastKeyAt) > 0.1
        if ok { lastKeyAt = Date() }; lock.unlock()
        guard let pb = pb, ok else { keyOnFirstSet(); return }
        encoder.encode(pb, pts: CMClockGetTime(CMClockGetHostTimeClock()), captureUs: hostUs(), forceKey: true)
    }

    private func keyOnFirstSet() { lock.lock(); keyOnFirst = true; lock.unlock() }

    /// The phone's Qualcomm decoder keeps the newest frame until the next input arrives, so on a static screen the last
    /// change would show ~1.5 s late. Re-encode the same picture 16 ms after the last real frame (a tiny P-frame) to push it out; the pushed copy itself stays held, which is invisible because it is identical.
    private func pushWhenIdle() {
        let now = Date.timeIntervalSinceReferenceDate
        lock.lock(); gen += 1; let g = gen
        if lastFrameAt > 0 { ema = ema * 0.8 + min(now - lastFrameAt, 0.1) * 0.2 }
        lastFrameAt = now
        let wait = min(max(0.016, ema * 2.2), 0.05); lock.unlock()
        for delay in [wait] {
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self else { return }
                self.lock.lock(); let pb = self.lastPB; let same = self.gen == g; self.lock.unlock()
                guard same, let pb = pb else { return }
                let us = hostUs(); dupUs.insert(us); traceUs[us] = delay
                self.encoder.encode(pb, pts: CMClockGetTime(CMClockGetHostTimeClock()), captureUs: us, forceKey: false)
            }
        }
    }
}
