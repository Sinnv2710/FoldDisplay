import Foundation

/// Refresh rate and resolution chosen in the menu. Stored in ~/.config/folddisplay/display.json.
/// Resolution is a percentage of the phone's own pixel size, so the picture always keeps the phone's shape.
final class DisplayPrefs {
    static let scales = [100, 85, 75, 66, 50]
    static func hzChoices(maxHz: Int) -> [Int] { [30, 60, 90, 120].filter { $0 <= max(maxHz, 60) } }
    private static let file = NSHomeDirectory() + "/.config/folddisplay/display.json"
    private let lock = NSLock()
    private var _hz: Int, _scale: Int

    init(defaultHz: Int) {
        let d = (try? Data(contentsOf: URL(fileURLWithPath: DisplayPrefs.file))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Int] } ?? [:]
        _hz = min(max(defaultHz == 60 ? (d["hz"] ?? 60) : defaultHz, 24), 120)
        _scale = DisplayPrefs.scales.contains(d["scale"] ?? 100) ? (d["scale"] ?? 100) : 100
    }

    var hz: Int { get { lock.lock(); defer { lock.unlock() }; return _hz } set { lock.lock(); _hz = newValue; lock.unlock(); save() } }
    var scale: Int { get { lock.lock(); defer { lock.unlock() }; return _scale } set { lock.lock(); _scale = newValue; lock.unlock(); save() } }

    private func save() {
        try? FileManager.default.createDirectory(atPath: (DisplayPrefs.file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: ["hz": hz, "scale": scale], options: [.sortedKeys]) { try? d.write(to: URL(fileURLWithPath: DisplayPrefs.file)) }
    }

    func dims(native: (Int, Int), scale: Int) -> (Int, Int) {
        func even(_ v: Int) -> Int { max(2, (v * scale / 100) & ~1) }
        return (even(native.0), even(native.1))
    }
    func size(native: (Int, Int), fixed: Bool) -> (Int, Int) { fixed ? native : dims(native: native, scale: scale) }
    func label(native: (Int, Int), scale: Int) -> String {
        guard native.0 > 0 else { return "\(scale)%" }
        let d = dims(native: native, scale: scale); return "\(d.0)×\(d.1)"
    }
}
