import Foundation

/// Keeps `adb reverse` set up and the phone app running whenever the phone is plugged in and no client is connected.
final class Adb {
    private let path: String
    private let serial: String?
    private let port: UInt16
    private let hud: Bool
    private let launchOnPlug: Bool

    init(serial: String?, port: UInt16, hud: Bool, launchOnPlug: Bool) {
        self.serial = serial; self.port = port; self.hud = hud; self.launchOnPlug = launchOnPlug
        // The adb inside the app (so a Mac without Android tools works), then the usual install places.
        let bundled = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/adb").path
        let candidates = [bundled, "/opt/homebrew/bin/adb", "/usr/local/bin/adb", NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"]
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

    /// What the menu bar shows about the cable: "" nothing plugged in, "unauthorized" (accept the prompt on the phone), "offline", or "ready".
    private(set) var cable = ""

    func devices() -> [String] {
        let out = run(["devices"]).1.split(separator: "\n").dropFirst().map { $0.split(whereSeparator: { $0 == "\t" || $0 == " " }) }.filter { $0.count >= 2 }
        cable = out.contains { $0[1] == "device" } ? "ready" : (out.first.map { String($0[1]) } ?? "")
        return out.compactMap { $0[1] == "device" ? String($0[0]) : nil }
    }

    private var seen = Set<String>()

    /// Every few seconds: set the phone up when it appears (cable plugged in or host started).
    /// A phone that stays plugged in is not relaunched, so closing the app on the phone really closes it
    /// (use the menu bar "Reconnect phone" to open it again).
    func poll() {
        let all = devices()
        let target = serial.map { all.contains($0) ? [$0] : [] } ?? Array(all.prefix(1))
        let fresh = Set(target).subtracting(seen)
        seen = Set(target)
        for s in fresh { setUp(s, openApp: launchOnPlug) }
        // Still listed but the tunnel is gone (adb restarted, USB debugging toggled quickly): put it back, the phone app reconnects by itself.
        for s in target where !fresh.contains(s) {
            if !run(["-s", s, "reverse", "--list"], timeout: 3).1.contains("tcp:\(port)") {
                run(["-s", s, "reverse", "tcp:\(port)", "tcp:\(port)"]); log("phone \(s): tunnel was lost, restored")
            }
        }
    }

    /// Menu bar action: set up and open the app on the plugged-in phone now.
    func launch() {
        Thread.detachNewThread { [self] in
            let all = devices()
            if let s = serial.flatMap({ all.contains($0) ? $0 : nil }) ?? (serial == nil ? all.first : nil) { setUp(s, openApp: true) }
        }
    }

    /// `openApp`: also open the phone app and let it press Connect itself (--launch, or the menu bar "Open on phone").
    /// Without it only `adb reverse` is prepared and the user opens the app and presses Connect on the phone.
    private func setUp(_ s: String, openApp: Bool) {
        if !run(["-s", s, "shell", "pm", "path", "app.folddisplay"]).1.contains("package:"), let apk = apkPath() {
            log("installing the phone app on \(s)")
            run(["-s", s, "install", "-r", apk], timeout: 60)
        }
        run(["-s", s, "reverse", "tcp:\(port)", "tcp:\(port)"])
        if openApp { run(["-s", s, "shell", "am", "start", "-n", "app.folddisplay/.MainActivity", "--ez", "hud", hud ? "true" : "false", "--ez", "autostart", "true"]) }
        log("phone \(s) ready" + (openApp ? ", app opened" : ": open FoldDisplay on the phone and press Connect"))
    }

    /// APK next to the binary (repo layout) or from FOLDDISPLAY_APK.
    private func apkPath() -> String? {
        let bin = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var repo = bin.deletingLastPathComponent()
        while repo.path != "/", !FileManager.default.fileExists(atPath: repo.appendingPathComponent("android/gradlew").path) { repo.deleteLastPathComponent() }
        let inBundle = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/FoldDisplay.apk").path
        let c: [String?] = [ProcessInfo.processInfo.environment["FOLDDISPLAY_APK"], inBundle, repo.appendingPathComponent("android/app/build/outputs/apk/debug/app-debug.apk").path]
        return c.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0) }
    }

    func cleanup() {
        for s in devices() { run(["-s", s, "reverse", "--remove", "tcp:\(port)"], timeout: 3) }
    }
}
