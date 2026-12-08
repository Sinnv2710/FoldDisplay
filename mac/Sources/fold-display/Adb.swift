import Foundation

/// Keeps `adb reverse` set up and the phone app running whenever the phone is plugged in and no client is connected.
final class Adb {
    private let path: String
    private let serial: String?
    private let port: UInt16
    private let hud: Bool

    init(serial: String?, port: UInt16, hud: Bool) {
        self.serial = serial; self.port = port; self.hud = hud
        let candidates = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"]
        path = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "adb"
    }

    @discardableResult
    func run(_ args: [String], timeout: TimeInterval = 6) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return (p.terminationStatus, out)
    }

    func devices() -> [String] {
        run(["devices"]).1.split(separator: "\n").dropFirst().compactMap { l in
            let f = l.split(whereSeparator: { $0 == "\t" || $0 == " " })
            return f.count >= 2 && f[1] == "device" ? String(f[0]) : nil
        }
    }

    /// Call every few seconds while there is no client.
    func ensureConnected() {
        let all = devices()
        guard let s = serial.flatMap({ all.contains($0) ? $0 : nil }) ?? (serial == nil ? all.first : nil) else { return }
        run(["-s", s, "reverse", "tcp:\(port)", "tcp:\(port)"])
        run(["-s", s, "shell", "am", "start", "-n", "app.folddisplay/.MainActivity", "--ez", "hud", hud ? "true" : "false"])
    }

    func cleanup() {
        for s in devices() { run(["-s", s, "reverse", "--remove", "tcp:\(port)"], timeout: 3) }
    }
}
