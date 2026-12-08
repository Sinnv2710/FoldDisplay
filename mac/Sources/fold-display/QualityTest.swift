import Foundation
import AppKit
import VideoToolbox
import CoreVideo

/// `fold-display --selftest-quality`: encodes a static text chart with the app's own encoder settings, decodes it again
/// and prints how close the decoded picture is to the source (luma PSNR). No screen, no phone.
func selfTestQuality() -> Int32 {
    let w = 2184, h = 1968
    var xfer: VTPixelTransferSession?; VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &xfer)
    guard let x = xfer else { return 1 }
    /// The chart scrolled up by `off` pixels, as a video-range NV12 buffer (what ScreenCaptureKit hands to the encoder).
    func chart(_ off: Int) -> CVPixelBuffer? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        var y = CGFloat(h) - 80 + CGFloat(off)
        for _ in 0..<30 { for size in [22.0, 26.0, 30.0, 36.0] {
            ("The quick brown fox jumps over the lazy dog 0123456789 { } [ ] ( ) < > = + - /" as NSString).draw(at: NSPoint(x: 40, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black]); y -= size + 18 } }
        NSColor.systemBlue.setFill(); NSRect(x: 1300, y: 200 + off, width: 700, height: 300).fill()
        ("white text on blue 0123456789" as NSString).draw(at: NSPoint(x: 1320, y: 330 + off), withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white])
        var nv: CVPixelBuffer?, bg: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &nv)
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &bg)
        guard let nv12 = nv, let b = bg, let img = ctx.makeImage() else { return nil }
        CVPixelBufferLockBaseAddress(b, [])
        CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        CVPixelBufferUnlockBaseAddress(b, [])
        VTPixelTransferSessionTransferImage(x, from: b, to: nv12); return nv12
    }
    let still = chart(0)!
    let scroll: [CVPixelBuffer] = (0..<40).map { chart($0 * 18)! }   // 18 px per frame, about 1080 px/s at 60 fps

    func lumaPSNR(_ a: CVPixelBuffer, _ d: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(d, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(d, .readOnly) }
        let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0)!.assumingMemoryBound(to: UInt8.self), pd = CVPixelBufferGetBaseAddressOfPlane(d, 0)!.assumingMemoryBound(to: UInt8.self)
        let sa = CVPixelBufferGetBytesPerRowOfPlane(a, 0), sd = CVPixelBufferGetBytesPerRowOfPlane(d, 0)
        var se = 0.0
        for r in 0..<h { for c in 0..<w { let e = Double(pa[r * sa + c]) - Double(pd[r * sd + c]); se += e * e } }
        let mse = se / Double(w * h); return mse == 0 ? 99 : 10 * log10(255 * 255 / mse)
    }

    func run(_ name: String, mbps: Int, llrc: Bool, maxQP: Int?, fps: Int, moving: Bool = false) {
        let nv12 = still
        guard let enc = Encoder(width: w, height: h, fps: fps, bitrate: mbps * 1_000_000, hevc: false, llrc: llrc, maxQP: maxQP) else { print("\(name): encoder failed"); return }
        var dec: VTDecompressionSession?; var decoded: [CVPixelBuffer] = []; var sizes: [Int] = []
        let lock = NSLock()
        enc.onSample = { sb in
            lock.lock(); sizes.append(CMSampleBufferGetTotalSampleSize(sb))
            if dec == nil, let fd = CMSampleBufferGetFormatDescription(sb) {
                VTDecompressionSessionCreate(allocator: nil, formatDescription: fd, decoderSpecification: nil, imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] as CFDictionary, outputCallback: nil, decompressionSessionOut: &dec)
            }
            let d = dec; lock.unlock()
            if let d = d { VTDecompressionSessionDecodeFrame(d, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { _, _, pb, _, _ in if let pb = pb { lock.lock(); decoded.append(pb); lock.unlock() } } }
        }
        let t0 = CMClockGetTime(CMClockGetHostTimeClock())
        for i in 0..<40 {
            enc.encode(moving ? scroll[i] : nv12, pts: CMTimeAdd(t0, CMTime(value: Int64(i), timescale: CMTimeScale(fps))), captureUs: 0, forceKey: i == 0)
            Thread.sleep(forTimeInterval: 1.0 / Double(fps))
        }
        Thread.sleep(forTimeInterval: 0.6)
        if let d = dec { VTDecompressionSessionWaitForAsynchronousFrames(d) }
        lock.lock(); let n = decoded.count, first = decoded.first, last = decoded.last; let sz = sizes; lock.unlock()
        guard let f = first, let l = last else { print("\(name): no decoded frames"); return }
        if moving {
            lock.lock(); let all = decoded; lock.unlock()
            let idx = Array(8..<min(all.count, 40)); let avg = idx.map { lumaPSNR(scroll[$0], all[$0]) }.reduce(0, +) / Double(max(idx.count, 1))
            print(String(format: "%@  avg %5.1f KB/frame  scrolling PSNR avg %.1f dB (frames 8-%d)", name.padding(toLength: 28, withPad: " ", startingAt: 0), Double(sz.reduce(0, +)) / Double(max(sz.count, 1)) / 1000, avg, idx.last ?? 0))
            enc.invalidate(); return
        }
        print(String(format: "%@  key %6.1f KB  later avg %5.1f KB  PSNR first %.1f dB  after %d frames %.1f dB", name.padding(toLength: 28, withPad: " ", startingAt: 0), Double(sz.first ?? 0) / 1000, Double(sz.dropFirst().reduce(0, +)) / Double(max(sz.count - 1, 1)) / 1000, lumaPSNR(nv12, f), n, lumaPSNR(nv12, l)))
        enc.invalidate()
    }
    print("static text chart \(w)x\(h), 40 identical frames; higher dB = sharper (40 dB+ is visually clean)")
    for fps in [60] {
        run("LLRC on  25 Mbps @\(fps)", mbps: 25, llrc: true, maxQP: nil, fps: fps)
    }
    print("scrolling chart, 18 px per frame:")
    for (m, l) in [(25, true), (50, true), (100, true), (25, false), (100, false)] { run("scroll LLRC \(l ? "on " : "off") \(m) Mbps", mbps: m, llrc: l, maxQP: nil, fps: 60, moving: true) }
    run("scroll LLRC on 100 maxQP 26", mbps: 100, llrc: true, maxQP: 26, fps: 60, moving: true)
    return 0
}
