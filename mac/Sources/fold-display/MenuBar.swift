import AppKit
import SwiftUI

/// Menu bar item with a popover (see docs/ui-design.html). Runs the main run loop.
@MainActor
final class MenuBar: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: PopoverView(m: model))
        item.button?.target = self
        item.button?.action = #selector(toggle)
        refresh()
        // First launch: show the system prompts once and open the popover so the missing permissions are visible.
        if !Permissions.screen || !Permissions.accessibility {
            Permissions.requestScreen()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in if self?.popover.isShown == false { self?.toggle() } }
        }
        if CommandLine.arguments.contains("--show-popover") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.toggle() } }   // test aid
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    private var lastCable = ""
    private func refresh() {
        model.refresh()
        // A phone was just plugged in and has not connected by itself: show the popover so the next step is visible.
        if lastCable == "" && model.cableState != "" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self = self, !self.model.connected, self.model.cableState != "", !self.popover.isShown else { return }
                self.toggle()
            }
        }
        lastCable = model.cableState
        item.button?.image = MenuBar.glyph(active: model.streaming)
        item.button?.toolTip = model.streaming ? "FoldDisplay: streaming to \(model.phone)" : "FoldDisplay"
    }

    @objc private func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        model.refresh()
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Template image (follows light/dark): Mac screen, Fold screen, filled when streaming.
    static func glyph(active: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.setStroke(); NSColor.black.setFill()
            let mac = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 5, width: 11, height: 8), xRadius: 1.6, yRadius: 1.6); mac.lineWidth = 1.4; mac.stroke()
            NSBezierPath(roundedRect: NSRect(x: 0.5, y: 2.6, width: 13, height: 1.3), xRadius: 0.65, yRadius: 0.65).fill()
            let fold = NSBezierPath(roundedRect: NSRect(x: 15, y: 4.5, width: 4, height: 9), xRadius: 1.4, yRadius: 1.4)
            if active { fold.fill() } else { fold.lineWidth = 1.3; fold.stroke() }
            return true
        }
        img.isTemplate = true
        return img
    }

    nonisolated static func run(model: AppModel) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let bar = MainActor.assumeIsolated { MenuBar(model: model) }
        withExtendedLifetime(bar) { NSApplication.shared.run() }
        exit(0)
    }
}
