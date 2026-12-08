// Draws the FoldDisplay app icon (Mac screen + Fold screen joined by a cable) at 1024 px.
// usage: swiftc -O tools/make-icon.swift -o .scratch/make-icon && .scratch/make-icon assets/icon-1024.png
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let S = 1024.0
let img = NSImage(size: NSSize(width: S, height: S), flipped: false) { _ in
    let ctx = NSGraphicsContext.current!.cgContext
    // macOS icon grid: 824 px rounded square centred in 1024
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [NSColor(red: 0.07, green: 0.10, blue: 0.14, alpha: 1).cgColor, NSColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    // soft teal glow behind the glyph
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [NSColor(red: 0.37, green: 0.92, blue: 0.83, alpha: 0.22).cgColor, NSColor(red: 0.37, green: 0.92, blue: 0.83, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 520), startRadius: 0, endCenter: CGPoint(x: 512, y: 520), endRadius: 430, options: [])
    ctx.restoreGState()

    let teal = NSColor(red: 0.37, green: 0.92, blue: 0.83, alpha: 1)
    teal.setStroke(); teal.setFill()
    // Mac screen (left, landscape)
    let mac = NSBezierPath(roundedRect: NSRect(x: 214, y: 440, width: 330, height: 232), xRadius: 34, yRadius: 34)
    mac.lineWidth = 30; mac.stroke()
    NSBezierPath(roundedRect: NSRect(x: 170, y: 392, width: 418, height: 26), xRadius: 13, yRadius: 13).fill()
    // Fold inner screen (right, nearly square, with the hinge line)
    let fold = NSBezierPath(roundedRect: NSRect(x: 668, y: 424, width: 150, height: 264), xRadius: 38, yRadius: 38)
    fold.lineWidth = 30; fold.stroke()
    let hinge = NSBezierPath(); hinge.move(to: NSPoint(x: 743, y: 462)); hinge.line(to: NSPoint(x: 743, y: 650)); hinge.lineWidth = 12
    NSColor(red: 0.37, green: 0.92, blue: 0.83, alpha: 0.55).setStroke(); hinge.stroke()
    // cable: three dots
    teal.setFill()
    for i in 0..<3 { NSBezierPath(ovalIn: NSRect(x: 586 + CGFloat(i) * 26, y: 551, width: 14, height: 14)).fill() }
    return true
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
