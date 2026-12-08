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
