import AppKit

/// Menu bar item: shows whether the phone is connected, with a Quit entry. Runs the main run loop.
final class MenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusLine = NSMenuItem(title: "Waiting for the phone", action: nil, keyEquivalent: "")
    private let state: () -> (connected: Bool, size: String)

    init(state: @escaping () -> (connected: Bool, size: String)) {
        self.state = state
        super.init()
        let m = NSMenu()
        statusLine.isEnabled = false
        m.addItem(statusLine)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Quit FoldDisplay", action: #selector(quit), keyEquivalent: "q"))
        m.items.last?.target = self
        item.menu = m
        refresh()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let s = state()
        item.button?.title = s.connected ? "▣ Fold" : "▢ Fold"
        statusLine.title = s.connected ? "Streaming \(s.size)" : "Waiting for the phone (plug in the cable)"
    }

    @objc private func quit() { shutdown() }

    static func run(state: @escaping () -> (connected: Bool, size: String)) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let bar = MenuBar(state: state)
        withExtendedLifetime(bar) { NSApplication.shared.run() }
        exit(0)
    }
}
