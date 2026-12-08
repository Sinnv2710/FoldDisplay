import Foundation
import AppKit
import ApplicationServices

/// Moves the windows of chosen apps onto the FoldDisplay screen, once per window and per phone session,
/// so you can still drag one away. List app names or bundle ids, one per line, in ~/.config/folddisplay/pins.txt
/// (lines starting with # are ignored). Needs Accessibility permission, like touch.
enum PinRules {
    static let file = NSHomeDirectory() + "/.config/folddisplay/pins.txt"
    static let template = "# One app per line: a name (Signal, Terminal) or a bundle id (com.apple.Terminal).\n# Their windows move to the Fold screen when the phone connects.\n"

    static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    static func matches(_ rules: [String], name: String?, bundle: String?) -> Bool {
        rules.contains { r in r.caseInsensitiveCompare(name ?? "\u{0}") == .orderedSame || r.caseInsensitiveCompare(bundle ?? "\u{0}") == .orderedSame }
    }

    /// Where a window should go, or nil when it already is on the display. Keeps its size when it fits.
    static func target(window w: CGRect, display b: CGRect) -> CGRect? {
        if b.contains(CGPoint(x: w.midX, y: w.midY)) { return nil }
        let size = CGSize(width: min(w.width, b.width - 40), height: min(w.height, b.height - 60))
        return CGRect(x: b.minX + 20, y: b.minY + 40, width: size.width, height: size.height)
    }

    static func current() -> [String] { parse((try? String(contentsOfFile: file, encoding: .utf8)) ?? "") }

    static func add(_ name: String) {
        ensureFile()
        var t = (try? String(contentsOfFile: file, encoding: .utf8)) ?? template
        if current().contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return }
        if !t.hasSuffix("\n") { t += "\n" }
        try? (t + name + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }

    static func remove(_ name: String) {
        guard let t = try? String(contentsOfFile: file, encoding: .utf8) else { return }
        let kept = t.split(separator: "\n", omittingEmptySubsequences: false).filter { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) != .orderedSame }
        try? kept.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }

    static func ensureFile() {
        if !FileManager.default.fileExists(atPath: file) {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? template.write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}

final class Pins {
    private var moved = Set<String>()
    private var session: CGDirectDisplayID = 0

    /// Call every couple of seconds while the display exists.
    func tick(displayID: CGDirectDisplayID) {
        if displayID != session { session = displayID; moved.removeAll() }
        guard let text = try? String(contentsOfFile: PinRules.file, encoding: .utf8) else { return }
        let rules = PinRules.parse(text)
        guard !rules.isEmpty, AXIsProcessTrusted() else { return }
        let b = CGDisplayBounds(displayID)
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && PinRules.matches(rules, name: app.localizedName, bundle: app.bundleIdentifier) {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &ref) == .success, let wins = ref as? [AXUIElement] else { continue }
            for (i, w) in wins.enumerated() {
                var tr: CFTypeRef?; AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &tr)
                let key = "\(app.processIdentifier)|\(i)|\((tr as? String) ?? "")"
                guard !moved.contains(key), let f = frame(of: w), let t = PinRules.target(window: f, display: b) else { continue }
                moved.insert(key)
                var pos = t.origin, size = t.size
                if let pv = AXValueCreate(.cgPoint, &pos) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv) }
                if let sv = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv) }
                log("pinned \(app.localizedName ?? "?") window to the Fold screen")
            }
        }
    }

    private func frame(of w: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &s) == .success else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }
}
