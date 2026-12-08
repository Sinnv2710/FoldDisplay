import Foundation
import ScreenCaptureKit
import CoreMedia

/// ScreenCaptureKit capture of one display. Delivers complete frames only.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let displayID: CGDirectDisplayID
    private let width: Int, height: Int, fps: Int
    private let queue = DispatchQueue(label: "fd.capture", qos: .userInteractive)
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?
    var onStop: ((Error) -> Void)?

    init(displayID: CGDirectDisplayID, width: Int, height: Int, fps: Int) {
        self.displayID = displayID; self.width = width; self.height = height; self.fps = fps
    }

    func start() async throws {
        var display: SCDisplay?
        for _ in 0..<20 {   // the new display needs a moment before ScreenCaptureKit lists it
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            display = content.displays.first { $0.displayID == displayID }
            if display != nil { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        guard let display = display else { throw NSError(domain: "fd", code: 1, userInfo: [NSLocalizedDescriptionKey: "virtual display \(displayID) not visible to ScreenCaptureKit"]) }
        let cfg = SCStreamConfiguration()
        cfg.width = width; cfg.height = height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        cfg.queueDepth = 3
        cfg.showsCursor = true
        cfg.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() async { try? await stream?.stopCapture() }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = atts.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        onFrame?(pb, CMSampleBufferGetPresentationTimeStamp(sb))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { onStop?(error) }
}
