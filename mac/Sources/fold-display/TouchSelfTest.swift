import Foundation
import CoreGraphics

/// `fold-display --selftest-touch`: feeds synthetic fingers into the gesture recogniser and checks what it would post.
/// Nothing is posted to the system, so it cannot move your cursor or click anything.
final class RecordingSink: EventSink {
    var log: [String] = []
    var scrollDY = 0, scrollDX = 0, zoomDY = 0
    func mouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton, clicks: Int) {
        log.append("\(type.rawValue):\(clicks)")
    }
    func scroll(dx: Int32, dy: Int32, zoom: Bool, at p: CGPoint) {
        if zoom { zoomDY += Int(dy) } else { scrollDX += Int(dx); scrollDY += Int(dy) }
        log.append(zoom ? "zoom" : "scroll")
    }
    func reset() { log = []; scrollDY = 0; scrollDX = 0; zoomDY = 0 }
}

func selfTestTouch() -> Int32 {
    let sink = RecordingSink()
    let g = Gestures(sink: sink, bounds: { CGRect(x: 0, y: 0, width: 1000, height: 1000) })
    var fails = 0
    func n(_ v: Double) -> UInt16 { UInt16(max(0, min(65535, v / 1000 * 65535))) }
    func t(_ a: UInt8, _ id: UInt8, _ x: Double, _ y: Double) { g.touch(action: a, id: id, x: n(x), y: n(y)) }
    func wait(_ s: Double) { Thread.sleep(forTimeInterval: s); g.flush() }
    func check(_ name: String, _ ok: Bool, _ info: String) { print(ok ? "PASS" : "FAIL", name, info); if !ok { fails += 1 } }
    let LD = CGEventType.leftMouseDown.rawValue, LU = CGEventType.leftMouseUp.rawValue, LG = CGEventType.leftMouseDragged.rawValue
    let RD = CGEventType.rightMouseDown.rawValue, RU = CGEventType.rightMouseUp.rawValue

    t(0, 0, 100, 100); wait(0.05); t(2, 0, 100, 100); wait(0.6)
    check("tap = one click", sink.log.filter { $0 == "\(LD):1" }.count == 1 && sink.log.filter { $0 == "\(LU):1" }.count == 1, "\(sink.log)")

    sink.reset(); t(0, 0, 100, 100); wait(0.03); t(2, 0, 100, 100); wait(0.1); t(0, 0, 102, 101); wait(0.03); t(2, 0, 102, 101); wait(0.1)
    check("quick second tap = double click", sink.log.contains("\(LD):2"), "\(sink.log)")

    wait(0.5); sink.reset(); t(0, 0, 200, 200); wait(0.02); t(1, 0, 230, 230); wait(0.02); t(1, 0, 300, 300); wait(0.02); t(2, 0, 300, 300); wait(0.05)
    check("one-finger move = drag", sink.log.contains("\(LD):1") && sink.log.contains("\(LG):1") && sink.log.last == "\(LU):1", "\(sink.log)")

    sink.reset(); t(0, 0, 400, 400); wait(0.7)
    check("hold = right click, no left click", sink.log.contains("\(RD):1") && sink.log.contains("\(RU):1") && !sink.log.contains("\(LD):1"), "\(sink.log)")
    t(2, 0, 400, 400); wait(0.05)
    check("release after hold does nothing more", sink.log.count == 3, "\(sink.log)")

    sink.reset(); t(0, 0, 500, 500); wait(0.1); t(0, 1, 560, 500); wait(0.02)
    for i in 1...16 { t(1, 0, 500, 500 + Double(i) * 5); t(1, 1, 560, 500 + Double(i) * 5); wait(0.016) }   // 80 px; the first 10 only lock the gesture, so the margin over 40 stays wide on a slow runner
    t(2, 1, 560, 580); t(2, 0, 500, 580); wait(0.02)
    check("two-finger vertical move = scroll, no mouse click", abs(sink.scrollDY) >= 40 && sink.scrollDX == 0 && !sink.log.contains { $0.hasPrefix("1:") || $0 == "\(LD):1" }, "dy=\(sink.scrollDY) dx=\(sink.scrollDX)")
    let before = sink.scrollDY
    wait(0.6)
    check("fling keeps scrolling after lift (momentum)", sink.scrollDY > before + 10, "extra \(sink.scrollDY - before)")

    wait(1.2); sink.reset(); t(0, 0, 500, 500); wait(0.1); t(0, 1, 560, 500); wait(0.02)
    for i in 1...10 { t(1, 0, 500 - Double(i) * 8, 500); t(1, 1, 560 + Double(i) * 8, 500); wait(0.016) }
    t(2, 1, 640, 500); t(2, 0, 420, 500); wait(0.1)
    check("two fingers spreading = zoom (Ctrl+scroll)", sink.zoomDY > 50 && sink.scrollDY == 0, "zoom=\(sink.zoomDY) scroll=\(sink.scrollDY)")

    sink.reset(); wait(0.2); t(0, 0, 100, 100); wait(0.02); t(1, 0, 150, 150); wait(0.02); t(0, 1, 300, 150); wait(0.02)
    check("second finger during a drag releases the mouse", sink.log.contains("\(LD):1") && sink.log.contains("\(LU):1"), "\(sink.log)")
    t(2, 1, 300, 150); t(2, 0, 150, 150); wait(0.05)

    sink.reset(); wait(0.2); t(0, 0, 100, 100); t(2, 0, 100, 100); wait(0.6)
    check("no stray right click after a tap", !sink.log.contains("\(RD):1"), "\(sink.log)")
    let rules = PinRules.parse("# c\nSignal\n  com.apple.Terminal \n\n")
    check("pins file parsing", rules == ["Signal", "com.apple.Terminal"], "\(rules)")
    check("pins match name or bundle id, any case", PinRules.matches(rules, name: "signal", bundle: nil) && PinRules.matches(rules, name: "Terminal", bundle: "com.apple.Terminal") && !PinRules.matches(rules, name: "Safari", bundle: "com.apple.Safari"), "")
    let disp = CGRect(x: -1092, y: 0, width: 1092, height: 984)
    check("window off the display is moved onto it", PinRules.target(window: CGRect(x: 100, y: 100, width: 800, height: 600), display: disp).map { disp.contains($0) } == true, "")
    check("window already on the display is left alone", PinRules.target(window: CGRect(x: -900, y: 100, width: 500, height: 400), display: disp) == nil, "")
    check("big window is shrunk to fit", PinRules.target(window: CGRect(x: 0, y: 0, width: 3000, height: 2000), display: disp).map { disp.contains($0) } == true, "")
    final class FakePB: PasteboardLike { var changeCount = 0; var s: String?; func text() -> String? { s }; func set(_ v: String) { s = v; changeCount += 1 } }
    let fp = FakePB(); var sent: [String] = []
    let cs = ClipSync(pasteboard: fp, send: { sent.append($0) })
    fp.set("from mac"); cs.poll(); cs.poll()
    check("mac copy is sent once", sent == ["from mac"], "\(sent)")
    cs.received("from phone")
    check("phone text lands on the Mac pasteboard", fp.s == "from phone", "\(fp.s ?? "nil")")
    cs.poll()
    check("no echo back to the phone", sent == ["from mac"], "\(sent)")
    fp.set("again"); cs.poll()
    check("next mac copy is sent", sent == ["from mac", "again"], "\(sent)")
    fp.set(String(repeating: "x", count: ClipSync.maxBytes + 1)); cs.poll()
    check("oversized text is not sent", sent.count == 2, "")
    print(fails == 0 ? "ALL PASS" : "\(fails) FAILED")
    return fails == 0 ? 0 : 1
}
