import Foundation
import AppKit

protocol PasteboardLike: AnyObject {
    var changeCount: Int { get }
    func text() -> String?
    func set(_ s: String)
}

final class SystemPasteboard: PasteboardLike {
    private let pb = NSPasteboard.general
    var changeCount: Int { pb.changeCount }
    func text() -> String? { pb.string(forType: .string) }
    func set(_ s: String) { pb.clearContents(); pb.setString(s, forType: .string) }
}

/// Text clipboard in both directions. Echo-safe: text that just came from the phone is not sent back.
final class ClipSync {
    static let maxBytes = 64 * 1024
    private let pb: PasteboardLike
    private let send: (String) -> Void
    private var seen: Int
    private var fromPeer: String?
    private let lock = NSLock()

    init(pasteboard: PasteboardLike, send: @escaping (String) -> Void) { pb = pasteboard; self.send = send; seen = pasteboard.changeCount }

    /// Call every ~0.5 s while a phone is connected.
    func poll() {
        lock.lock(); defer { lock.unlock() }
        guard Settings.shared.clipboard else { seen = pb.changeCount; return }
        guard pb.changeCount != seen else { return }
        seen = pb.changeCount
        guard let t = pb.text(), !t.isEmpty, t.utf8.count <= ClipSync.maxBytes, t != fromPeer else { return }
        send(t)
    }

    func received(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        guard Settings.shared.clipboard, s.utf8.count <= ClipSync.maxBytes else { return }
        fromPeer = s
        if pb.text() != s { pb.set(s) }
        seen = pb.changeCount
    }

    /// A new phone session starts from the current clipboard, so old content is not pushed on connect.
    func resetBaseline() { lock.lock(); seen = pb.changeCount; lock.unlock() }
}

enum LoginItem {
    static let label = "app.folddisplay.host"
    static var plist: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }

    /// `activate`: also load it into launchd now (CLI). The popover only writes the file, because a second host would fight for the port.
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plist) }

    static func install(activate: Bool = true) -> Int32 {
        let bin = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(label)</string>
        <key>ProgramArguments</key><array><string>\(bin)</string></array>
        <key>RunAtLoad</key><true/>
        <key>ProcessType</key><string>Interactive</string>
        <key>LaunchEvents</key><dict><key>com.apple.iokit.matching</key><dict>
        <key>phone-plugged-in</key><dict><key>IOProviderClass</key><string>IOUSBHostDevice</string><key>idVendor</key><integer>1256</integer><key>IOMatchLaunchStream</key><true/></dict>
        </dict></dict>
        </dict></plist>
        """
        try? FileManager.default.createDirectory(atPath: (plist as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        do { try xml.write(toFile: plist, atomically: true, encoding: .utf8) } catch { print("cannot write \(plist): \(error)"); return 1 }
        if !activate { return 0 }
        _ = sh(["bootout", "gui/\(getuid())/\(label)"])
        let r = sh(["bootstrap", "gui/\(getuid())", plist])
        print(r == 0 ? "FoldDisplay will start at login (\(bin))" : "launchctl bootstrap failed (\(r)); the plist is at \(plist)")
        return r
    }

    static func uninstall(activate: Bool = true) -> Int32 {
        if activate { _ = sh(["bootout", "gui/\(getuid())/\(label)"]) }
        try? FileManager.default.removeItem(atPath: plist)
        print("FoldDisplay no longer starts at login")
        return 0
    }

    private static func sh(_ a: [String]) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = a
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit(); return p.terminationStatus
    }
}
