import Foundation

/// Switches shown in the menu bar popover. Stored in ~/.config/folddisplay/settings.json.
/// The command line flags --no-clipboard and --no-touch still win for that run.
final class Settings {
    static let shared = Settings()
    private static let file = NSHomeDirectory() + "/.config/folddisplay/settings.json"
    private let lock = NSLock()
    private var values: [String: Bool]
    private var forcedOff = Set<String>()

    private init() {
        values = (try? Data(contentsOf: URL(fileURLWithPath: Settings.file))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Bool] } ?? [:]
    }

    func forceOff(_ key: String) { lock.lock(); forcedOff.insert(key); lock.unlock() }

    func get(_ key: String) -> Bool { lock.lock(); defer { lock.unlock() }; return !forcedOff.contains(key) && (values[key] ?? (key != "touch")) }   // touch is off until switched on in the popover

    func set(_ key: String, _ on: Bool) {
        lock.lock(); values[key] = on; let copy = values; lock.unlock()
        try? FileManager.default.createDirectory(atPath: (Settings.file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: copy, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: Settings.file)) }
    }

    var clipboard: Bool { get { get("clipboard") } set { set("clipboard", newValue) } }
    var touch: Bool { get { get("touch") } set { set("touch", newValue) } }
}
