import Foundation
import CoreGraphics
import ApplicationServices

/// Where gesture output goes. The real one posts CGEvents; the self-test records them.
protocol EventSink: AnyObject {
    func mouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton, clicks: Int)
    /// Pixel scroll; `zoom` = Ctrl held (browsers, Maps and Preview zoom on Ctrl+scroll).
    func scroll(dx: Int32, dy: Int32, zoom: Bool, at p: CGPoint)
}

final class CGSink: EventSink {
    func mouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton, clicks: Int) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        e.post(tap: .cghidEventTap)
    }
    func scroll(dx: Int32, dy: Int32, zoom: Bool, at p: CGPoint) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
        e.location = p
        if zoom { e.flags.insert(.maskControl) }
        e.post(tap: .cghidEventTap)
    }
}

/// Turns raw per-finger touches into mouse behaviour:
/// tap = click, quick second tap = double click, hold 0.5 s = right click, one-finger move = drag,
/// two fingers moving together = scroll (with momentum), two fingers spreading = zoom (Ctrl+scroll).
final class Gestures {
    private enum Mode { case idle, pending, drag, longPress, multi, ended }

    static let holdSeconds = 0.5, tapGap = 0.35, moveSlop = 8.0, lockSlop = 10.0

    private let sink: EventSink
    private let bounds: () -> CGRect
    private let q = DispatchQueue(label: "fd.gesture", qos: .userInteractive)
    private var pts: [UInt8: CGPoint] = [:]
    private var mode = Mode.idle
    private var start = CGPoint.zero, last = CGPoint.zero
    private var downAt = Date.distantPast
    private var gen = 0
    private var lastTapAt = Date.distantPast, lastTapP = CGPoint.zero, lastClicks = 0
    // two-finger state
    private var kind = 0                       // 0 undecided, 1 scroll, 2 zoom
    private var c0 = CGPoint.zero, d0 = 0.0, cPrev = CGPoint.zero, dPrev = 0.0
    private var carry = CGPoint.zero
    private var velocity = CGPoint.zero, velAt = Date()
    private var momentumGen = 0
    /// +1: fingers moving down scroll the content down (natural). FD_SCROLL_SIGN=-1 flips it.
    private let sign = Double(ProcessInfo.processInfo.environment["FD_SCROLL_SIGN"] ?? "") ?? 1

    init(sink: EventSink, bounds: @escaping () -> CGRect) { self.sink = sink; self.bounds = bounds }

    func touch(action: UInt8, id: UInt8, x: UInt16, y: UInt16) {
        let b = bounds()
        let p = CGPoint(x: b.minX + Double(x) / 65535 * b.width, y: b.minY + Double(y) / 65535 * b.height)
        q.async { self.handle(action, id, p) }
    }

    func flush() { q.sync {} }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    private func twoFinger() -> (c: CGPoint, d: Double)? {
        let ids = pts.keys.sorted()
        guard ids.count >= 2 else { return nil }
        let a = pts[ids[0]]!, b = pts[ids[1]]!
        return (CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), dist(a, b))
    }

    private func handle(_ action: UInt8, _ id: UInt8, _ p: CGPoint) {
        switch action {
        case 0: down(id, p)
        case 1: move(id, p)
        default: up(id, p)
        }
    }

    private func down(_ id: UInt8, _ p: CGPoint) {
        momentumGen += 1
        pts[id] = p
        if mode == .ended { return }
        if pts.count == 1 {
            mode = .pending; start = p; last = p; downAt = Date(); gen += 1
            let g = gen
            sink.mouse(.mouseMoved, p, button: .left, clicks: 0)
            q.asyncAfter(deadline: .now() + Gestures.holdSeconds) { [self] in
                guard gen == g, mode == .pending else { return }
                mode = .longPress
                sink.mouse(.rightMouseDown, start, button: .right, clicks: 1)
                sink.mouse(.rightMouseUp, start, button: .right, clicks: 1)
            }
        } else if mode != .multi {
            gen += 1
            if mode == .drag { sink.mouse(.leftMouseUp, last, button: .left, clicks: 1) }
            mode = .multi; kind = 0; carry = .zero; velocity = .zero
            if let t = twoFinger() { c0 = t.c; d0 = t.d; cPrev = t.c; dPrev = t.d }
        }
    }

    private func move(_ id: UInt8, _ p: CGPoint) {
        guard pts[id] != nil else { return }
        pts[id] = p
        switch mode {
        case .pending:
            if dist(p, start) > Gestures.moveSlop {
                gen += 1; mode = .drag
                sink.mouse(.leftMouseDown, start, button: .left, clicks: 1)
                sink.mouse(.leftMouseDragged, p, button: .left, clicks: 1)
                last = p
            }
        case .drag:
            sink.mouse(.leftMouseDragged, p, button: .left, clicks: 1); last = p
        case .multi:
            guard let t = twoFinger() else { return }
            if kind == 0 {
                let dc = dist(t.c, c0), dd = abs(t.d - d0)
                guard max(dc, dd) > Gestures.lockSlop else { return }
                kind = dd > dc ? 2 : 1
                cPrev = t.c; dPrev = t.d
                if kind == 1 { velAt = Date() }
                return
            }
            if kind == 1 {
                let now = Date(), dt = max(now.timeIntervalSince(velAt), 0.001); velAt = now
                let dx = (t.c.x - cPrev.x) * sign, dy = (t.c.y - cPrev.y) * sign
                velocity = CGPoint(x: velocity.x * 0.6 + dx / dt * 0.4, y: velocity.y * 0.6 + dy / dt * 0.4)
                emitScroll(dx, dy, zoom: false, at: t.c)
            } else {
                emitScroll(0, (t.d - dPrev) * 0.8, zoom: true, at: t.c)
            }
            cPrev = t.c; dPrev = t.d
        default: break
        }
    }

    private func up(_ id: UInt8, _ p: CGPoint) {
        guard pts.removeValue(forKey: id) != nil else { return }
        switch mode {
        case .pending:
            gen += 1
            let now = Date()
            let again = now.timeIntervalSince(lastTapAt) < Gestures.tapGap && dist(start, lastTapP) < 20
            let clicks = again ? min(lastClicks + 1, 3) : 1
            sink.mouse(.leftMouseDown, start, button: .left, clicks: clicks)
            sink.mouse(.leftMouseUp, start, button: .left, clicks: clicks)
            lastTapAt = now; lastTapP = start; lastClicks = clicks
            mode = .idle
        case .drag:
            sink.mouse(.leftMouseUp, p, button: .left, clicks: 1); mode = .idle
        case .longPress:
            mode = .idle
        case .multi:
            if pts.count < 2 {
                if kind == 1 { startMomentum(at: cPrev) }
                mode = .ended
            }
        default: break
        }
        if pts.isEmpty { mode = .idle }
    }

    private func emitScroll(_ dx: Double, _ dy: Double, zoom: Bool, at p: CGPoint) {
        let tx = dx + carry.x, ty = dy + carry.y
        let ix = Int32(tx.rounded(.towardZero)), iy = Int32(ty.rounded(.towardZero))
        carry = CGPoint(x: tx - Double(ix), y: ty - Double(iy))
        if ix != 0 || iy != 0 { sink.scroll(dx: ix, dy: iy, zoom: zoom, at: p) }
    }

    /// Fling: keep scrolling with decaying speed after the fingers lift.
    private func startMomentum(at p: CGPoint) {
        guard Date().timeIntervalSince(velAt) < 0.08, hypot(velocity.x, velocity.y) > 150 else { return }
        momentumGen += 1
        let g = momentumGen
        var v = velocity
        func tick() {
            q.asyncAfter(deadline: .now() + 0.008) { [self] in
                guard momentumGen == g else { return }
                v = CGPoint(x: v.x * 0.95, y: v.y * 0.95)
                if hypot(v.x, v.y) < 20 { return }
                emitScroll(v.x * 0.008, v.y * 0.008, zoom: false, at: p)
                tick()
            }
        }
        tick()
    }
}

/// Phone touches -> mouse events on the virtual display. Needs Accessibility permission.
final class Input {
    private let gestures: Gestures

    init(displayID: CGDirectDisplayID) {
        gestures = Gestures(sink: CGSink(), bounds: { CGDisplayBounds(displayID) })
        if !AXIsProcessTrusted() {
            log("touch: Accessibility permission missing for this terminal app. Touch will not move the mouse until it is granted (System Settings > Privacy & Security > Accessibility).")
        }
    }

    func touch(action: UInt8, id: UInt8, x: UInt16, y: UInt16) { gestures.touch(action: action, id: id, x: x, y: y) }
}
