// P0 spike: virtual display -> ScreenCaptureKit -> VideoToolbox H.264 -> out.h264 (Annex-B).
// usage: spike-capture [width height fps seconds out.h264]
import Foundation
import CoreGraphics
import ScreenCaptureKit
import VideoToolbox
import CVD

let args = CommandLine.arguments
let width  = args.count > 1 ? Int(args[1])! : 1968
let height = args.count > 2 ? Int(args[2])! : 2184
let fps    = args.count > 3 ? Int(args[3])! : 60
let seconds = args.count > 4 ? Double(args[4])! : 6
let outPath = args.count > 5 ? args[5] : "out.h264"

func fail(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }

// 1. Virtual display
let desc = CGVirtualDisplayDescriptor()
desc.queue = DispatchQueue.main
desc.name = "FoldDisplay"
desc.maxPixelsWide = UInt32(width)
desc.maxPixelsHigh = UInt32(height)
desc.sizeInMillimeters = CGSize(width: 170, height: 189)
desc.vendorID = 0xF01D
desc.productID = 0x0001
desc.serialNum = 1
desc.terminationHandler = { _, _ in print("virtual display terminated") }
let vd = CGVirtualDisplay(descriptor: desc)
let settings = CGVirtualDisplaySettings()
settings.hiDPI = 0
settings.modes = [CGVirtualDisplayMode(width: UInt32(width), height: UInt32(height), refreshRate: Double(fps))]
guard vd.apply(settings) else { fail("applySettings failed") }
let displayID = vd.displayID
print("virtual display id=\(displayID) bounds=\(CGDisplayBounds(displayID))")

// 2. Encoder
var session: VTCompressionSession?
let outURL = URL(fileURLWithPath: outPath)
FileManager.default.createFile(atPath: outPath, contents: nil)
let outFile = try! FileHandle(forWritingTo: outURL)
var encodedFrames = 0, keyFrames = 0, bytes = 0
var encodeMsSum = 0.0
let startCodes: [UInt8] = [0, 0, 0, 1]

func writeAnnexB(_ sb: CMSampleBuffer, isKey: Bool) {
    var data = Data()
    if isKey, let fd = CMSampleBufferGetFormatDescription(sb) {
        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        for i in 0..<count {
            var p: UnsafePointer<UInt8>?; var n = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            if let p = p { data.append(contentsOf: startCodes); data.append(p, count: n) }
        }
    }
    guard let bb = CMSampleBufferGetDataBuffer(sb) else { return }
    var len = 0; var ptr: UnsafeMutablePointer<CChar>?
    CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
    guard let base = ptr else { return }
    var off = 0
    while off + 4 <= len {   // AVCC (4-byte length) -> Annex-B
        var nalLen: UInt32 = 0
        memcpy(&nalLen, base + off, 4); nalLen = UInt32(bigEndian: nalLen)
        data.append(contentsOf: startCodes)
        data.append(Data(bytes: base + off + 4, count: Int(nalLen)))
        off += 4 + Int(nalLen)
    }
    outFile.write(data); bytes += data.count
}

let status = VTCompressionSessionCreate(
    allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
    encoderSpecification: [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary,
    imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
guard status == noErr, let session = session else { fail("VTCompressionSessionCreate failed: \(status)") }
func set(_ k: CFString, _ v: CFTypeRef) { VTSessionSetProperty(session, key: k, value: v) }
set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
set(kVTCompressionPropertyKey_AverageBitRate, 25_000_000 as CFNumber)
set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 2 as CFNumber)
VTCompressionSessionPrepareToEncodeFrames(session)

// 3. Capture
final class Output: NSObject, SCStreamOutput {
    var captured = 0
    let session: VTCompressionSession
    init(session: VTCompressionSession) { self.session = session }
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = atts.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        captured += 1
        let t0 = CFAbsoluteTimeGetCurrent()
        VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sb),
                                        duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { st, _, esb in
            guard st == noErr, let esb = esb else { return }
            encodeMsSum += (CFAbsoluteTimeGetCurrent() - t0) * 1000
            let atts = CMSampleBufferGetSampleAttachmentsArray(esb, createIfNecessary: false) as? [[CFString: Any]]
            let isKey = !((atts?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
            if isKey { keyFrames += 1 }
            encodedFrames += 1
            writeAnnexB(esb, isKey: isKey)
        }
    }
}

Task {
    do {
        try await Task.sleep(nanoseconds: 1_500_000_000)   // let the display register
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let d = content.displays.first(where: { $0.displayID == displayID }) else {
            fail("virtual display \(displayID) not visible to ScreenCaptureKit (displays: \(content.displays.map { $0.displayID }))")
        }
        let cfg = SCStreamConfiguration()
        cfg.width = width; cfg.height = height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        cfg.queueDepth = 3
        cfg.showsCursor = true
        let stream = SCStream(filter: SCContentFilter(display: d, excludingWindows: []), configuration: cfg, delegate: nil)
        let out = Output(session: session)
        try stream.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "capture"))
        try await stream.startCapture()
        print("capturing \(seconds)s ...")

        // Wiggle the cursor on the virtual display so the (otherwise static) screen produces frames.
        let b = CGDisplayBounds(displayID); let saved = CGEvent(source: nil)?.location ?? .zero
        let t0 = Date()
        while Date().timeIntervalSince(t0) < seconds {
            let a = Date().timeIntervalSince(t0) * 4
            CGWarpMouseCursorPosition(CGPoint(x: b.midX + cos(a) * b.width * 0.3, y: b.midY + sin(a) * b.height * 0.3))
            try await Task.sleep(nanoseconds: 8_000_000)
        }
        CGWarpMouseCursorPosition(saved)
        try await stream.stopCapture()
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        outFile.closeFile()
        let avg = encodedFrames > 0 ? encodeMsSum / Double(encodedFrames) : 0
        print(String(format: "captured=%d encoded=%d keyframes=%d bytes=%d (%.1f Mbps) avg capture->encoded=%.1f ms",
                     out.captured, encodedFrames, keyFrames, bytes, Double(bytes) * 8 / seconds / 1e6, avg))
        print("wrote \(outPath)")
        exit(0)
    } catch {
        fail("error: \(error)")
    }
}
RunLoop.main.run()
