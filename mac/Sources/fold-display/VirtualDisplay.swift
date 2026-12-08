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
    }

    var bounds: CGRect { CGDisplayBounds(id) }
}
