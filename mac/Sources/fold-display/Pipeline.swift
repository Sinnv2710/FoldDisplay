import Foundation
import CoreMedia
import CoreVideo

/// One streaming session at a fixed size: virtual display -> capture -> encoder. Rebuilt when the phone size changes.
final class Pipeline {
    let width: Int, height: Int, fps: Int
    let vd: VirtualDisplay
    let encoder: Encoder
    let capture: Capture
    let input: Input
    private let lock = NSLock()
    private var lastPB: CVPixelBuffer?
    private var lastKeyAt = Date.distantPast
    private var keyOnFirst = true

    init?(width: Int, height: Int, fps: Int, bitrate: Int,
          onCapture: @escaping () -> Void, onEncoded: @escaping (Data, Bool, Int64, Double) -> Void) {
        self.width = width; self.height = height; self.fps = fps
        guard let vd = VirtualDisplay(width: width, height: height, fps: fps),
              let enc = Encoder(width: width, height: height, fps: fps, bitrate: bitrate) else { return nil }
        self.vd = vd; self.encoder = enc
        self.capture = Capture(displayID: vd.id, width: width, height: height, fps: fps)
        self.input = Input(displayID: vd.id)
        enc.onFrame = onEncoded
        capture.onFrame = { [unowned self] pb, pts in
            onCapture()
            self.lock.lock(); self.lastPB = pb; let first = self.keyOnFirst; self.keyOnFirst = false; self.lock.unlock()
            // captureUs = the moment the frame reaches us (SCK's own timestamp is slightly ahead of the host clock).
            self.encoder.encode(pb, pts: pts, captureUs: hostUs(), forceKey: first)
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
}
