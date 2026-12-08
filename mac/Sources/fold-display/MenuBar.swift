import AppKit

/// Menu bar item: shows whether the phone is connected, with a Quit entry. Runs the main run loop.
final class MenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusLine = NSMenuItem(title: "Waiting for the phone", action: nil, keyEquivalent: "")
    private let state: () -> (connected: Bool, phone: String, size: String)
    private let reconnect: () -> Void
    private let pins: () -> Void

    init(reconnect: @escaping () -> Void, pins: @escaping () -> Void, state: @escaping () -> (connected: Bool, phone: String, size: String)) {
        self.state = state; self.reconnect = reconnect; self.pins = pins
        super.init()
        let m = NSMenu()
        statusLine.isEnabled = false
        m.addItem(statusLine)
        m.addItem(.separator())
        let r = NSMenuItem(title: "Open on phone", action: #selector(reopen), keyEquivalent: "r"); r.target = self
        m.addItem(r)
        let e = NSMenuItem(title: "Edit pinned apps…", action: #selector(editPins), keyEquivalent: ""); e.target = self
        m.addItem(e)
        m.addItem(NSMenuItem(title: "Quit FoldDisplay", action: #selector(quit), keyEquivalent: "q"))
        m.items.last?.target = self
        item.menu = m
        refresh()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let s = state()
        item.button?.title = s.connected ? "▣ Fold" : "▢ Fold"
        statusLine.title = s.connected ? "\(s.phone) (USB): \(s.size)" : "No phone connected (plug in the cable, open FoldDisplay on it)"
    }

    @objc private func editPins() { pins() }
    @objc private func reopen() { reconnect() }
    @objc private func quit() { shutdown() }

    static func run(reconnect: @escaping () -> Void, pins: @escaping () -> Void, state: @escaping () -> (connected: Bool, phone: String, size: String)) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let bar = MenuBar(reconnect: reconnect, pins: pins, state: state)
        withExtendedLifetime(bar) { NSApplication.shared.run() }
        exit(0)
    }
}
