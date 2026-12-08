// Draws on the FoldDisplay virtual display only, without touching the real cursor or taking focus.
// usage: pattern anim|pulse [seconds]   anim = moving bars every frame, pulse = one colour flip every 3 s
import AppKit

let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "anim"
let seconds = CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2]) ?? 20 : 20
NSApplication.shared.setActivationPolicy(.accessory)

guard let screen = NSScreen.screens.first(where: { s in
    let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
    return CGDisplayVendorNumber(id) == 0xF01D
}) else { print("no FoldDisplay screen"); exit(2) }

final class PatternView: NSView {
    var t = 0.0
    override func draw(_ r: NSRect) {
        let cols: [NSColor] = [.systemRed, .systemGreen, .systemBlue, .systemYellow]
        if mode == "text" {   // static sharpness chart: small text, thin lines, a colour edge
            NSColor.white.setFill(); bounds.fill()
            var y = bounds.height - 40
            for (i, size) in [11.0, 12.0, 13.0, 15.0, 18.0, 24.0].enumerated() {
                ("The quick brown fox jumps over the lazy dog 0123456789 \(Int(size)) pt" as NSString).draw(at: NSPoint(x: 20, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black])
                y -= size + 14
                if i == 3 { NSColor.systemBlue.setFill(); NSRect(x: 20, y: y, width: 300, height: 14).fill(); NSColor.white.setFill(); ("white on blue" as NSString).draw(at: NSPoint(x: 24, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white]); y -= 30 }
            }
            NSColor.black.setStroke(); for i in 0..<8 { let p = NSBezierPath(); p.lineWidth = 1; p.move(to: NSPoint(x: 20, y: y - Double(i) * 6)); p.line(to: NSPoint(x: 320, y: y - Double(i) * 6)); p.stroke() }
            return
        }
        if mode == "pulse" { cols[Int(t) % cols.count].setFill(); bounds.fill(); return }
        NSColor.black.setFill(); bounds.fill()
        let w = bounds.width / 8
        for i in 0..<9 { cols[i % 4].setFill(); NSRect(x: (Double(i) * w + t * 400).truncatingRemainder(dividingBy: bounds.width + w) - w, y: 0, width: w, height: bounds.height).fill() }
    }
}
let win = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
let view = PatternView(frame: screen.frame); win.contentView = view
win.level = .screenSaver; win.ignoresMouseEvents = true; win.isOpaque = true
win.orderFrontRegardless()
let t0 = Date()

let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
    let e = Date().timeIntervalSince(t0)
    let t = mode == "pulse" ? floor(e / 3) : e
    if t != view.t { view.t = t; view.needsDisplay = true; view.displayIfNeeded() }
    if e > seconds { exit(0) }
}
RunLoop.main.add(timer, forMode: .common)
print("pattern \(mode) on \(screen.frame)")
NSApplication.shared.run()
