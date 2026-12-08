import Foundation

/// One-second summary on stderr: fps, bitrate, and where the milliseconds go.
final class Stats {
    private let lock = NSLock()
    private var captured = 0, encoded = 0, bytes = 0
    private var enc: [Double] = [], e2e: [Double] = [], rtt: [Double] = []
    private var hist: [Double] = []
    private var lastFps = 0, lastE2E = 0.0

    /// Last second's fps and e2e p50, and the last 60 seconds of e2e p50 for the popover sparkline.
    func snapshot() -> (fps: Int, e2e: Double, history: [Double]) { lock.lock(); defer { lock.unlock() }; return (lastFps, lastE2E, hist) }

    func capture() { lock.lock(); captured += 1; lock.unlock() }
    func encode(bytes b: Int, ms: Double) { lock.lock(); encoded += 1; bytes += b; enc.append(ms); lock.unlock() }
    func pong(ms: Double) { lock.lock(); rtt.append(ms); lock.unlock() }
    func ack(ms: Double) { lock.lock(); e2e.append(ms); lock.unlock() }

    private func pct(_ a: [Double], _ p: Double) -> Double {
        guard !a.isEmpty else { return 0 }
        let s = a.sorted(); return s[min(s.count - 1, Int(Double(s.count) * p))]
    }

    func line(dropped: Int, client: Bool, size: String) -> String {
        lock.lock(); defer { lock.unlock() }
        // e2e = from the moment ScreenCaptureKit hands over the frame to the moment the phone releases it to the
        // screen (+ ack return trip). Real glass-to-glass adds the wait for capture and the panel scan-out.
        let l = String(format: "%@ | cap %3d fps | enc %3d | %5.1f Mbps | encode p50 %4.1f ms | link rtt p50 %4.1f ms | e2e p50 %5.1f p95 %5.1f ms (%d acks) | dropped %d | phone %@",
                       size, captured, encoded, Double(bytes) * 8 / 1e6, pct(enc, 0.5), pct(rtt, 0.5), pct(e2e, 0.5), pct(e2e, 0.95), e2e.count, dropped, client ? "yes" : "no")
        lastFps = captured; lastE2E = pct(e2e, 0.5)
        if !e2e.isEmpty { hist.append(lastE2E); if hist.count > 60 { hist.removeFirst() } }
        captured = 0; encoded = 0; bytes = 0; enc.removeAll(); e2e.removeAll(); rtt.removeAll()
        return l
    }
}
