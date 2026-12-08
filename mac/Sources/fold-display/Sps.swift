import Foundation

/// Rewrites an H.264 SPS so its VUI declares bitstream_restriction with max_num_reorder_frames = 0.
/// Without that, hardware decoders assume a deep reorder window and hold frames back (measured: ~20 ms on the Fold).
enum Sps {
    private struct Bits {
        var bits: [UInt8] = []; var pos = 0
        init(_ rbsp: [UInt8]) { for b in rbsp { for i in (0..<8).reversed() { bits.append((b >> UInt8(i)) & 1) } } }
        mutating func u(_ n: Int) -> UInt32? {
            guard pos + n <= bits.count else { return nil }
            var v: UInt32 = 0; for _ in 0..<n { v = (v << 1) | UInt32(bits[pos]); pos += 1 }; return v
        }
        mutating func ue() -> UInt32? {
            var zeros = 0
            while true { guard let b = u(1) else { return nil }; if b == 1 { break }; zeros += 1; if zeros > 31 { return nil } }
            if zeros == 0 { return 0 }
            guard let r = u(zeros) else { return nil }
            return (UInt32(1) << UInt32(zeros)) - 1 + r
        }
        mutating func se() -> Int32? { guard let k = ue() else { return nil }; return k & 1 == 1 ? Int32((k + 1) / 2) : -Int32(k / 2) }
        mutating func skipScaling(_ size: Int) -> Bool {
            var last: Int32 = 8, next: Int32 = 8
            for _ in 0..<size {
                if next != 0 { guard let d = se() else { return false }; next = (last + d + 256) % 256 }
                if next != 0 { last = next }
            }
            return true
        }
        mutating func skipHrd() -> Bool {
            guard let cnt = ue(), u(4) != nil, u(4) != nil else { return false }
            for _ in 0...Int(cnt) { guard ue() != nil, ue() != nil, u(1) != nil else { return false } }
            return u(5) != nil && u(5) != nil && u(5) != nil && u(5) != nil
        }
    }

    private struct Writer {
        var bits: [UInt8] = []
        mutating func u(_ v: UInt32, _ n: Int) { for i in (0..<n).reversed() { bits.append(UInt8((v >> UInt32(i)) & 1)) } }
        mutating func ue(_ v: UInt32) { let x = v + 1; let len = 32 - x.leadingZeroBitCount; u(0, len - 1); u(x, len) }
        mutating func trailing() { bits.append(1); while bits.count % 8 != 0 { bits.append(0) } }
        var bytes: [UInt8] {
            stride(from: 0, to: bits.count, by: 8).map { i in (0..<8).reduce(UInt8(0)) { ($0 << 1) | bits[i + $1] } }
        }
    }

    struct Info { var vuiFlagPos = 0, hasVui = false, restrPos = 0, hadRestriction = false
                  var maxRefFrames = 1, reorder: UInt32?, dpb: UInt32? }

    private static func parse(_ rbsp: [UInt8]) -> Info? {
        var r = Bits(rbsp); var i = Info()
        guard let profile = r.u(8), r.u(8) != nil, r.u(8) != nil, r.ue() != nil else { return nil }
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(Int(profile)) {
            guard let chroma = r.ue() else { return nil }
            if chroma == 3 { guard r.u(1) != nil else { return nil } }
            guard r.ue() != nil, r.ue() != nil, r.u(1) != nil, let scaling = r.u(1) else { return nil }
            if scaling == 1 {
                for k in 0..<(chroma != 3 ? 8 : 12) {
                    guard let f = r.u(1) else { return nil }
                    if f == 1 && !r.skipScaling(k < 6 ? 16 : 64) { return nil }
                }
            }
        }
        guard r.ue() != nil, let pocType = r.ue() else { return nil }
        if pocType == 0 { guard r.ue() != nil else { return nil } }
        else if pocType == 1 {
            guard r.u(1) != nil, r.se() != nil, r.se() != nil, let n = r.ue() else { return nil }
            for _ in 0..<Int(n) { guard r.se() != nil else { return nil } }
        }
        guard let refs = r.ue(), r.u(1) != nil, r.ue() != nil, r.ue() != nil, let frameMbsOnly = r.u(1) else { return nil }
        i.maxRefFrames = Int(refs)
        if frameMbsOnly == 0 { guard r.u(1) != nil else { return nil } }
        guard r.u(1) != nil, let crop = r.u(1) else { return nil }
        if crop == 1 { for _ in 0..<4 { guard r.ue() != nil else { return nil } } }
        i.vuiFlagPos = r.pos
        guard let vui = r.u(1) else { return nil }
        i.hasVui = vui == 1
        guard i.hasVui else { return i }
        guard let ar = r.u(1) else { return nil }
        if ar == 1 { guard let idc = r.u(8) else { return nil }; if idc == 255 { guard r.u(16) != nil, r.u(16) != nil else { return nil } } }
        guard let ov = r.u(1) else { return nil }
        if ov == 1 { guard r.u(1) != nil else { return nil } }
        guard let vs = r.u(1) else { return nil }
        if vs == 1 {
            guard r.u(3) != nil, r.u(1) != nil, let cd = r.u(1) else { return nil }
            if cd == 1 { guard r.u(8) != nil, r.u(8) != nil, r.u(8) != nil else { return nil } }
        }
        guard let cl = r.u(1) else { return nil }
        if cl == 1 { guard r.ue() != nil, r.ue() != nil else { return nil } }
        guard let ti = r.u(1) else { return nil }
        if ti == 1 { guard r.u(32) != nil, r.u(32) != nil, r.u(1) != nil else { return nil } }
        guard let nal = r.u(1) else { return nil }
        if nal == 1 && !r.skipHrd() { return nil }
        guard let vcl = r.u(1) else { return nil }
        if vcl == 1 && !r.skipHrd() { return nil }
        if nal == 1 || vcl == 1 { guard r.u(1) != nil else { return nil } }
        guard r.u(1) != nil else { return nil }          // pic_struct_present_flag
        i.restrPos = r.pos
        guard let br = r.u(1) else { return nil }
        if br == 1 {
            i.hadRestriction = true
            guard r.u(1) != nil, r.ue() != nil, r.ue() != nil, r.ue() != nil, r.ue() != nil,
                  let reorder = r.ue(), let dpb = r.ue() else { return nil }
            i.reorder = reorder; i.dpb = dpb
        }
        return i
    }

    private static func unescape(_ d: ArraySlice<UInt8>) -> [UInt8] {
        var out: [UInt8] = []; var zeros = 0
        for b in d { if zeros >= 2 && b == 3 { zeros = 0; continue }; out.append(b); zeros = b == 0 ? zeros + 1 : 0 }
        return out
    }
    private static func escape(_ d: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []; var zeros = 0
        for b in d { if zeros >= 2 && b <= 3 { out.append(3); zeros = 0 }; out.append(b); zeros = b == 0 ? zeros + 1 : 0 }
        return out
    }

    /// `nal` = SPS NAL unit without start code. Returns the rewritten NAL and a one-line description, or nil to keep the original.
    static func lowLatency(_ nal: [UInt8]) -> (nal: [UInt8], note: String)? {
        guard nal.count > 4, nal[0] & 0x1f == 7 else { return nil }
        let rbsp = unescape(nal[1...])
        guard let info = parse(rbsp) else { return nil }
        let wantDpb = UInt32(max(info.maxRefFrames, 1))
        if info.hadRestriction, info.reorder == 0, let d = info.dpb, d <= wantDpb { return (nal, "SPS already declares reorder 0 (dpb \(d))") }
        let src = Bits(rbsp)
        var w = Writer()
        if info.hasVui {
            w.bits = Array(src.bits[0..<info.restrPos])
        } else {
            w.bits = Array(src.bits[0..<info.vuiFlagPos])
            w.u(1, 1)                       // vui_parameters_present_flag
            for _ in 0..<8 { w.u(0, 1) }    // aspect, overscan, video signal, chroma loc, timing, nal hrd, vcl hrd, pic_struct
        }
        w.u(1, 1)                           // bitstream_restriction_flag
        w.u(1, 1)                           // motion_vectors_over_pic_boundaries_flag
        w.ue(0); w.ue(0); w.ue(15); w.ue(15)
        w.ue(0)                             // max_num_reorder_frames
        w.ue(wantDpb)                       // max_dec_frame_buffering
        w.trailing()
        let out = [nal[0]] + escape(w.bytes)
        guard let check = parse(unescape(out[1...])), check.hadRestriction, check.reorder == 0, check.dpb == wantDpb else { return nil }
        return (out, "SPS rewritten: vui \(info.hasVui ? "present" : "added"), old reorder \(info.reorder.map(String.init) ?? "none") dpb \(info.dpb.map(String.init) ?? "none") -> reorder 0 dpb \(wantDpb) (refs \(info.maxRefFrames))")
    }
}
