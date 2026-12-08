import Foundation
import VideoToolbox
import CoreMedia

/// H.264 low-latency encoder: no B-frames, real-time, Annex-B output with in-band SPS/PPS on key frames.
final class Encoder {
    private var session: VTCompressionSession!
    private let lock = NSLock()
    /// (annexB, isKey, captureUs, encodeMs)
    var onFrame: ((Data, Bool, Int64, Double) -> Void)?
    var onSample: ((CMSampleBuffer) -> Void)?   // raw output, used by --selftest-quality
    private let startCode = Data([0, 0, 0, 1])
    private var spsLogged = false

    private let hevc: Bool

    init?(width: Int, height: Int, fps: Int, bitrate: Int, hevc: Bool = false, llrc: Bool? = nil, maxQP: Int? = nil) {
        self.hevc = hevc
        var s: VTCompressionSession?
        // Low-latency rate control caps the Apple Silicon encoder near 450 megapixels per second (Sunshine issue 5814); FD_LLRC=0 turns it off for comparison.
        let spec = ((llrc ?? (ProcessInfo.processInfo.environment["FD_LLRC"] != "0")) == false ? [:] : [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]) as CFDictionary
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                         codecType: hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, encoderSpecification: spec,
                                         imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil, compressionSessionOut: &s) == noErr,
              let session = s else { return nil }
        self.session = session
        func set(_ k: CFString, _ v: CFTypeRef) {
            let st = VTSessionSetProperty(session, key: k, value: v)
            if st != noErr { log("encoder: property \(k) not accepted (\(st))") }
        }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        let profiles: [String: CFString] = ["high": kVTProfileLevel_H264_High_AutoLevel, "main": kVTProfileLevel_H264_Main_AutoLevel,
                                            "baseline": kVTProfileLevel_H264_Baseline_AutoLevel,
                                            "cbaseline": kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel,
                                            "chigh": kVTProfileLevel_H264_ConstrainedHigh_AutoLevel]
        let pname = ProcessInfo.processInfo.environment["FD_PROFILE"] ?? "high"
        set(kVTCompressionPropertyKey_ProfileLevel, hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : (profiles[pname] ?? kVTProfileLevel_H264_High_AutoLevel))
        set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
        set(kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 4 as CFNumber)
        set(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_ReferenceBufferCount, 1 as CFNumber)   // every frame refers to the previous one only
        if let q = maxQP ?? Int(ProcessInfo.processInfo.environment["FD_MAXQP"] ?? "") { set(kVTCompressionPropertyKey_MaxAllowedFrameQP, q as CFNumber) }
        // Tag BT.709 so the phone decodes the same colors the Mac renders.
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    func encode(_ pb: CVPixelBuffer, pts: CMTime, captureUs: Int64, forceKey: Bool) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let props: CFDictionary? = forceKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        lock.lock(); defer { lock.unlock() }
        VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: pts, duration: .invalid,
                                        frameProperties: props, infoFlagsOut: nil) { [weak self] st, _, sb in
            guard let self = self, st == noErr, let sb = sb else { return }
            self.onSample?(sb)
            let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]]
            let isKey = !((atts?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
            let data = self.annexB(sb, key: isKey)
            self.onFrame?(data, isKey, captureUs, (CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
    }

    private func annexB(_ sb: CMSampleBuffer, key: Bool) -> Data {
        var d = Data()
        if key, let fd = CMSampleBufferGetFormatDescription(sb) {
            var count = 0
            let getSet = hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex : CMVideoFormatDescriptionGetH264ParameterSetAtIndex
            _ = getSet(fd, 0, nil, nil, &count, nil)
            for i in 0..<count {
                var p: UnsafePointer<UInt8>?; var n = 0
                _ = getSet(fd, i, &p, &n, nil, nil)
                guard let p = p else { continue }
                var nal = [UInt8](UnsafeBufferPointer(start: p, count: n))
                if !hevc, nal.first.map({ $0 & 0x1f == 7 }) == true, let r = Sps.lowLatency(nal) {
                    if !spsLogged { spsLogged = true; log("encoder: " + r.note) }
                    nal = r.nal
                }
                d.append(startCode); d.append(contentsOf: nal)
            }
        }
        guard let bb = CMSampleBufferGetDataBuffer(sb) else { return d }
        var len = 0; var ptr: UnsafeMutablePointer<CChar>?
        CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
        guard let base = ptr else { return d }
        var off = 0
        while off + 4 <= len {   // AVCC length-prefixed -> Annex-B
            var n: UInt32 = 0
            memcpy(&n, base + off, 4); n = UInt32(bigEndian: n)
            d.append(startCode); d.append(Data(bytes: base + off + 4, count: Int(n)))
            off += 4 + Int(n)
        }
        return d
    }

    func invalidate() { VTCompressionSessionInvalidate(session) }
}
