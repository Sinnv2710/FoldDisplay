import Foundation
import CoreMedia

/// Wire protocol shared with the Android client (see Client.kt). Message: u8 type, u32 length (BE), payload.
enum Msg {
    static let hello: UInt8 = 1   // phone -> mac: u16 w, u16 h, u16 hz
    static let config: UInt8 = 2  // mac -> phone: u8 codec, u16 w, u16 h, u8 fps
    static let video: UInt8 = 3   // mac -> phone: i64 captureUs, u8 flags, Annex-B
    static let ack: UInt8 = 4     // phone -> mac: i64 captureUs
    static let touch: UInt8 = 5   // phone -> mac: u8 action, u8 id, u16 x, u16 y
    static let keyReq: UInt8 = 6  // phone -> mac
    static let ping: UInt8 = 7    // both ways: i64 hostUs, echoed back unchanged
    static let clip: UInt8 = 8    // both ways: UTF-8 text (clipboard), max 64 KB
    static let start: UInt8 = 9   // phone -> mac: the Connect button, create the display and stream
    static let stop: UInt8 = 10   // phone -> mac: stop streaming, keep the link
    static let error: UInt8 = 12  // mac -> phone: UTF-8 text, why the Connect press did not work
    static let ready: UInt8 = 11  // mac -> phone: host is idle and waiting; payload = Mac name
}

extension Data {
    mutating func putU8(_ v: UInt8) { append(v) }
    mutating func putU16(_ v: UInt16) { var b = v.bigEndian; append(Data(bytes: &b, count: 2)) }
    mutating func putU32(_ v: UInt32) { var b = v.bigEndian; append(Data(bytes: &b, count: 4)) }
    mutating func putI64(_ v: Int64) { var b = v.bigEndian; append(Data(bytes: &b, count: 8)) }
    func u16(_ o: Int) -> UInt16 { (UInt16(self[startIndex + o]) << 8) | UInt16(self[startIndex + o + 1]) }
    func i64(_ o: Int) -> Int64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(self[startIndex + o + i]) }
        return Int64(bitPattern: v)
    }
}

func message(_ type: UInt8, _ payload: Data) -> Data {
    var d = Data(capacity: payload.count + 5)
    d.putU8(type); d.putU32(UInt32(payload.count)); d.append(payload)
    return d
}

/// Host clock in microseconds. ScreenCaptureKit timestamps use the same clock, so
/// (now - captureUs) is the real age of a frame.
func hostUs() -> Int64 { Int64(CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) * 1e6) }

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
