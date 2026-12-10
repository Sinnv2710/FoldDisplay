import Foundation
import Network
import AppKit

/// Lets a phone find this Mac on the network and ask for the display, for when the Mac app is running but nobody can find its menu bar icon.
/// Only the request travels over the network (one line of text); the picture still goes over the cable.
/// Protocol: phone sends "CALL <phone id> <model>\n", the Mac answers one line: OK, DENIED or NOPHONE (no cable / phone not allowed for adb).
final class CallListener {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "folddisplay.call")
    private static let allowedFile = NSHomeDirectory() + "/.config/folddisplay/allowed.txt"
    private let interactive: Bool
    /// Runs on the main queue: set the phone up over adb. Returns false when no matching phone is plugged in.
    var onCall: (_ model: String) -> Bool = { _ in false }

    init(interactive: Bool) { self.interactive = interactive }

    func start() {
        do {
            let l = try NWListener(using: .tcp)
            l.service = NWListener.Service(name: Host.current().localizedName ?? "Mac", type: "_folddisplay._tcp")
            l.newConnectionHandler = { [weak self] c in self?.handle(c) }
            l.stateUpdateHandler = { s in if case .failed(let e) = s { log("call listener failed: \(e)") } else if case .ready = s { log("call listener ready (Bonjour _folddisplay._tcp)") } }
            l.start(queue: queue); listener = l
        } catch { log("call listener could not start: \(error)") }
    }

    private func allowed() -> Set<String> {
        Set(((try? String(contentsOfFile: Self.allowedFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
    }
    private func allow(_ id: String) {
        var a = allowed(); a.insert(id)
        try? FileManager.default.createDirectory(atPath: (Self.allowedFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? a.sorted().joined(separator: "\n").write(toFile: Self.allowedFile, atomically: true, encoding: .utf8)
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 256) { [weak self] data, _, _, _ in
            guard let self = self, let d = data, let line = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { c.cancel(); return }
            let p = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard p.count >= 2, p[0] == "CALL", p[1].count >= 8, p[1].count <= 64, p[1].allSatisfy({ $0.isHexDigit || $0 == "-" }) else { self.reply(c, "BAD"); return }
            let id = p[1], model = p.count > 2 ? String(p[2].prefix(40)).filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "_" } : "Phone"
            log("call from phone \(model)")
            DispatchQueue.main.async {
                let ok = self.allowed().contains(id) || (self.interactive && self.ask(model: model))
                if !ok { self.reply(c, "DENIED"); return }
                self.allow(id)
                // adb can block a few seconds: not on the main queue
                DispatchQueue.global().async { self.reply(c, self.onCall(model) ? "OK" : "NOPHONE") }
            }
        }
    }

    @MainActor private func ask(model: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Use \"\(model)\" as a second display?"
        a.informativeText = "A phone on your network asked FoldDisplay to start. Allow it only if it is yours. The picture still goes over the cable."
        a.addButton(withTitle: "Allow"); a.addButton(withTitle: "Don't allow")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func reply(_ c: NWConnection, _ s: String) {
        c.send(content: (s + "\n").data(using: .utf8), completion: .contentProcessed { _ in c.cancel() })
    }
}
