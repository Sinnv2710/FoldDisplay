import Foundation
import CoreGraphics
import CVD

/// Private CGVirtualDisplay wrapper. macOS 27 makes this a 2x (Retina) display on its own.
final class VirtualDisplay {
    private let display: CGVirtualDisplay
    var id: CGDirectDisplayID { display.displayID }

    init?(width: Int, height: Int, fps: Int, name: String = "FoldDisplay") {
        let d = CGVirtualDisplayDescriptor()
        d.queue = DispatchQueue.main
        d.name = name
        d.maxPixelsWide = UInt32(width)
        d.maxPixelsHigh = UInt32(height)
        d.sizeInMillimeters = CGSize(width: 170, height: 189)
        d.vendorID = 0xF01D; d.productID = 0x0001; d.serialNum = 1
        d.terminationHandler = { _, _ in log("virtual display terminated") }
        display = CGVirtualDisplay(descriptor: d)
        let s = CGVirtualDisplaySettings()
        s.hiDPI = 0
        s.modes = [CGVirtualDisplayMode(width: UInt32(width), height: UInt32(height), refreshRate: Double(fps))]
        guard display.apply(s) else { return nil }
        Self.selectMode(display.displayID, width: width, height: height, fps: fps)
    }

    /// macOS starts the display in its own "Default" mode (half the size), which makes the capture a blurry upscale and undoes a size the user picked.
    /// Switch to the mode that has exactly the requested pixels (waits briefly: the display registers a moment after apply).
    private static func selectMode(_ id: CGDirectDisplayID, width: Int, height: Int, fps: Int) {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        for _ in 0..<20 {
            let all = (CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode]) ?? []
            let want = all.filter { $0.pixelWidth == width && $0.pixelHeight == height }
            if let m = want.min(by: { abs($0.refreshRate - Double(fps)) < abs($1.refreshRate - Double(fps)) ? true : false }) {
                if let cur = CGDisplayCopyDisplayMode(id), cur.pixelWidth == width, cur.pixelHeight == height { return }
                var cfg: CGDisplayConfigRef?
                if CGBeginDisplayConfiguration(&cfg) == .success, CGConfigureDisplayWithDisplayMode(cfg, id, m, nil) == .success {
                    CGCompleteDisplayConfiguration(cfg, .forSession); log("virtual display mode set to \(width)x\(height)"); return
                }
                CGCancelDisplayConfiguration(cfg)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        log("virtual display: could not select \(width)x\(height), macOS keeps its default mode")
    }

    var bounds: CGRect { CGDisplayBounds(id) }
}
