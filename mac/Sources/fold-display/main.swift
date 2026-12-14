// fold-display: use a Galaxy Z Fold as a wired second display for this Mac.
// The virtual display is created when the phone connects, at the phone's own screen size.
// usage: fold-display [--fps 60] [--mbps 25] [--port 27183] [--width W --height H] [--serial ID]
//                     [--no-adb] [--launch] [--no-menu] [--show-popover] [--no-clipboard] [--install-login|--uninstall-login] [--no-hud] [--no-touch] [--wiggle] [--seconds N]
import Foundation
import CoreMedia
import CoreVideo
import AppKit

var opts: [String: String] = [:]
var flags = Set<String>()
do {
    let a = Array(CommandLine.arguments.dropFirst()); var i = 0
    while i < a.count {
        let k = a[i]
        if k.hasPrefix("--"), i + 1 < a.count, !a[i + 1].hasPrefix("--") { opts[k] = a[i + 1]; i += 2 } else { flags.insert(k); i += 1 }
    }
}
if flags.contains("--install-login") { exit(LoginItem.install()) }
if flags.contains("--uninstall-login") { exit(LoginItem.uninstall()) }
if let out = opts["--render-popover"] { exit(MainActor.assumeIsolated { renderPopover(to: out, state: opts["--state"] ?? "streaming") }) }
if flags.contains("--selftest-touch") { exit(selfTestTouch()) }
if flags.contains("--selftest-quality") { exit(selfTestQuality()) }
let fpsFlag = Int(opts["--fps"] ?? "")   // --fps wins over the menu for this run
let displayPrefs = DisplayPrefs(defaultHz: fpsFlag ?? 60)
let mbpsFlag = Int(opts["--mbps"] ?? "")
let port = UInt16(opts["--port"] ?? "") ?? 27183
let fixedSize: (Int, Int)? = { if let w = Int(opts["--width"] ?? ""), let h = Int(opts["--height"] ?? "") { return (w, h) }; return nil }()
let runSeconds = Double(opts["--seconds"] ?? "")

let stats = Stats()
let dumpFile: FileHandle? = {   // --dump FILE: keep the exact stream sent to the phone, for offline analysis
    guard let p = opts["--dump"] else { return nil }
    FileManager.default.createFile(atPath: p, contents: nil); return FileHandle(forWritingAtPath: p)
}()
let server: Server
do { server = try Server(port: port) } catch { log("cannot listen on \(port): \(error)"); exit(1) }

let liveLock = NSLock()
var live: Pipeline?
func currentPipeline() -> Pipeline? { liveLock.lock(); defer { liveLock.unlock() }; return live }

/// Serialises pipeline rebuilds; the newest requested size wins.
actor Controller {
    private var busy = false
    private var wanted: (Int, Int, Int, Int)?
    private var current: (Int, Int, Int, Int)?
    private var dropAfter = false

    /// Phone gone: remove the virtual display so macOS moves its windows back to the real screens.
    func drop() async {
        wanted = nil
        if busy { dropAfter = true; return }
        await teardown()
    }

    /// Stops and releases the running pipeline (and with it its virtual display).
    private func dropLive() async {
        liveLock.lock(); var old = live; live = nil; liveLock.unlock()
        if let o = old { await o.stop(); old = nil; try? await Task.sleep(nanoseconds: 800_000_000) }   // let macOS drop the display
    }

    private func teardown() async {
        liveLock.lock(); let old = live; live = nil; liveLock.unlock()
        current = nil
        if let old = old { await old.stop(); log("virtual display removed") }
    }

    func want(_ w: Int, _ h: Int, _ f: Int, _ enc: Int) async {
        wanted = (w, h, f, enc); dropAfter = false
        if busy { return }
        busy = true
        while let (ww, hh, ff, ee) = wanted {
            wanted = nil
            if let c = current, c == (ww, hh, ff, ee) { currentPipeline()?.forceKey(); continue }
            current = await rebuild(ww, hh, ff) ? (ww, hh, ff, ee) : nil
            if current == nil { streaming = false; server.sendError("The Mac could not start the display. Check Screen Recording in the FoldDisplay menu bar icon."); server.sendReady() }
        }
        busy = false
        if dropAfter { dropAfter = false; await teardown() }
    }

    private func rebuild(_ w: Int, _ h: Int, _ fps: Int) async -> Bool {
        // Stop the old pipeline and let go of it before creating the next one: while it is alive its virtual display
        // still exists and macOS refuses a second display with the same identity.
        await dropLive()
        var made: Pipeline?
        for attempt in 1...4 {
            made = Pipeline(width: w, height: h, fps: fps, bitrate: (mbpsFlag ?? displayPrefs.mbps) * 1_000_000, hevc: displayPrefs.hevc,
                            onCapture: { stats.capture() },
                            onEncoded: { data, key, us, ms in stats.encode(bytes: data.count, ms: ms); dumpFile?.write(data); server.sendVideo(data, key: key, captureUs: us) })
            if made != nil { break }
            log("could not create the pipeline at \(w)x\(h) (attempt \(attempt))")
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        guard let p = made else { return false }
        let hevc = displayPrefs.hevc, bitrate = (mbpsFlag ?? displayPrefs.mbps) * 1_000_000
        do { try await p.start() } catch { log("capture failed: \(error)"); await p.stop(); return false }
        liveLock.lock(); live = p; liveLock.unlock()
        server.setConfig(width: w, height: h, fps: fps, hevc: hevc)
        log("streaming \(w)x\(h)@\(fps) \(hevc ? "HEVC" : "H.264") \(bitrate / 1_000_000) Mbps: virtual display \(p.vd.id) bounds \(p.vd.bounds)")
        return true
    }
}
let controller = Controller()

var phoneName = ""
var phoneSize = (0, 0)
let phoneHzFile = NSHomeDirectory() + "/.config/folddisplay/phone-hz.txt"
/// Highest refresh rate the phone reported last time, so the menu offers it before the phone connects.
let phoneSaved = ((try? String(contentsOfFile: phoneHzFile, encoding: .utf8)) ?? "").split(separator: " ").compactMap { Int($0) }   // hz [width height]
var phoneHz = phoneSaved.first ?? 60
let savedSize = phoneSaved.count >= 3 ? (phoneSaved[1], phoneSaved[2]) : (0, 0)   // only for the menu labels; phoneSize stays 0 until the phone connects
/// Size and refresh rate the Mac should stream, from the phone's screen and the choices in the menu.
func displayTarget() -> (w: Int, h: Int, fps: Int) {
    let (w, h) = displayPrefs.size(native: phoneSize, fixed: fixedSize != nil)
    return (w, h, displayPrefs.hz)
}
func applyDisplay() { let t = displayTarget(); Task { await controller.want(t.w, t.h, t.fps, displayPrefs.encKey) } }
var streaming = false   // true after the phone pressed Connect (or the app was opened with autostart)
server.onClient = { up, hello in
    guard up, let h = hello else {
        log("phone disconnected: removing the virtual display"); streaming = false
        Task { await controller.drop() }; return
    }
    clip?.resetBaseline()
    phoneName = h.name.isEmpty ? "Phone" : h.name
    phoneSize = fixedSize ?? (h.w & ~1, h.h & ~1)
    phoneHz = max(h.hz, 60)
    try? FileManager.default.createDirectory(atPath: (phoneHzFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? "\(phoneHz) \(phoneSize.0) \(phoneSize.1)".write(toFile: phoneHzFile, atomically: true, encoding: .utf8)
    log("phone connected: \(phoneName), screen \(h.w)x\(h.h) @\(h.hz) Hz")
    if streaming { applyDisplay() }   // rotation or fold while streaming
    else { server.sendReady() }
}
server.onStart = {
    guard phoneSize.0 > 0 else { return }
    if let t = ProcessInfo.processInfo.environment["FD_CLIPTEST"] { DispatchQueue.global().asyncAfter(deadline: .now() + 2) { server.sendClip(t) } }
    if streaming { return }
    guard Permissions.screen else {
        log("phone pressed Connect but Screen Recording is not allowed")
        Permissions.requestScreen()
        server.sendError("The Mac has not allowed Screen Recording for FoldDisplay yet. Open the FoldDisplay icon in the Mac menu bar and press Grant.")
        return
    }
    streaming = true
    log("phone pressed Connect")
    applyDisplay()
}
server.onStop = {
    log("phone pressed Disconnect"); streaming = false
    Task { await controller.drop(); server.sendReady() }
}
server.onKeyRequest = { currentPipeline()?.forceKey() }
server.onAck = { us in let ms = Double(hostUs() - us) / 1000; stats.ack(ms: ms); if ProcessInfo.processInfo.environment["FD_TRACE"] != nil { log(String(format: "ack %@ %.1f ms", dupUs.contains(us) ? "push" : "real", ms)) } }
server.onPong = { us in stats.pong(ms: Double(hostUs() - us) / 1000) }
let traceTouch = ProcessInfo.processInfo.environment["FD_TRACE"] != nil
if flags.contains("--no-touch") { Settings.shared.forceOff("touch") }
if flags.contains("--no-clipboard") { Settings.shared.forceOff("clipboard") }
server.onTouch = { a, id, x, y in
    if traceTouch { log("touch \(["down", "move", "up"][min(Int(a), 2)]) id \(id) x \(x) y \(y)") }
    if Settings.shared.touch { currentPipeline()?.input.touch(action: a, id: id, x: x, y: y) }
}
let clip = flags.contains("--no-clipboard") ? nil : ClipSync(pasteboard: SystemPasteboard(), send: { server.sendClip($0) })
server.onClip = { if ProcessInfo.processInfo.environment["FD_TRACE"] != nil { log("clip from phone \($0.utf8.count) bytes") }; clip?.received($0) }
let clipTimer = DispatchSource.makeTimerSource(queue: .global())
clipTimer.schedule(deadline: .now() + 1, repeating: 0.5)
clipTimer.setEventHandler { if server.hasClient { clip?.poll() } }
clipTimer.resume()
server.start()

let adb = Adb(serial: opts["--serial"], port: port, hud: !flags.contains("--no-hud"), launchOnPlug: flags.contains("--launch"))
if !flags.contains("--no-adb") {
    // The poll loop keeps `adb reverse` alive. A watchdog restarts the loop when it has not finished a round for 30 s
    // (a stuck adb call), so the phone never loses its cable path for good.
    let pollLock = NSLock()
    var pollGen = 0
    var pollBeat = Date()
    func startPollLoop() {
        pollLock.lock(); pollGen += 1; let gen = pollGen; pollBeat = Date(); pollLock.unlock()
        Thread.detachNewThread {
            while true {
                pollLock.lock(); let cur = pollGen; pollLock.unlock()
                if cur != gen { return }
                adb.poll()
                pollLock.lock(); if pollGen == gen { pollBeat = Date() }; pollLock.unlock()
                Thread.sleep(forTimeInterval: 3)
            }
        }
    }
    startPollLoop()
    Thread.detachNewThread {
        while true {
            Thread.sleep(forTimeInterval: 10)
            pollLock.lock(); let stale = Date().timeIntervalSince(pollBeat) > 30; pollLock.unlock()
            if stale { log("watchdog: adb poll stuck for 30 s, restarting it"); adb.run(["start-server"], timeout: 8); startPollLoop() }
        }
    }
}

let caller = CallListener(interactive: !flags.contains("--no-menu"))
caller.onCall = { adb.call(model: $0) }
caller.start()

if flags.contains("--wiggle") {   // test aid: keep the screen changing by moving the cursor on the virtual display
    Thread.detachNewThread {
        let t0 = Date()
        while true {
            if let vd = currentPipeline()?.vd {
                let b = vd.bounds, a = Date().timeIntervalSince(t0) * 3
                CGWarpMouseCursorPosition(CGPoint(x: b.midX + cos(a) * b.width * 0.3, y: b.midY + sin(a) * b.height * 0.3))
            }
            Thread.sleep(forTimeInterval: 0.008)
        }
    }
}

if let t = ProcessInfo.processInfo.environment["FD_TEST_SWITCH"] {   // "scale=75@10,hz=120@20": change menu options while streaming, like clicks in the popover
    for step in t.split(separator: ",") {
        let kv = step.split(separator: "@"); guard kv.count == 2, let at = Double(kv[1]) else { continue }
        let nv = kv[0].split(separator: "="); guard nv.count == 2, let v = Int(nv[1]) else { continue }
        DispatchQueue.main.asyncAfter(deadline: .now() + at) {
            log("test: menu choice \(kv[0])")
            if nv[0] == "scale" { displayPrefs.scale = v } else if nv[0] == "hz" { displayPrefs.hz = v } else if nv[0] == "mbps" { displayPrefs.mbps = v }
            if streaming && phoneSize.0 > 0 { applyDisplay() }
        }
    }
}
let pins = Pins()
PinRules.ensureFile()
let pinTimer = DispatchSource.makeTimerSource(queue: .global())
pinTimer.schedule(deadline: .now() + 2, repeating: 2)
pinTimer.setEventHandler { if let p = currentPipeline() { pins.tick(displayID: p.vd.id) } }
pinTimer.resume()

let pinger = DispatchSource.makeTimerSource(queue: .global())
pinger.schedule(deadline: .now() + 1, repeating: 0.1)
pinger.setEventHandler { server.sendPing() }
pinger.resume()

let ticker = DispatchSource.makeTimerSource(queue: .global())
ticker.schedule(deadline: .now() + 1, repeating: 1)
ticker.setEventHandler {
    let p = currentPipeline()
    log(stats.line(dropped: server.dropped, client: server.hasClient, size: p.map { "\($0.width)x\($0.height)" } ?? "no display"))
}
ticker.resume()

func shutdown() {
    log("shutting down")
    if !flags.contains("--no-adb") { adb.cleanup() }
    server.stop()
    exit(0)   // the virtual display disappears with the process
}
signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN)
let sigs = [SIGINT, SIGTERM].map { s -> DispatchSourceSignal in
    let src = DispatchSource.makeSignalSource(signal: s, queue: .main); src.setEventHandler { shutdown() }; src.resume(); return src
}
if let s = runSeconds { DispatchQueue.main.asyncAfter(deadline: .now() + s) { shutdown() } }

log("listening on 127.0.0.1:\(port); the display appears when the phone connects (adb reverse + app launch are automatic)")
if flags.contains("--no-menu") { RunLoop.main.run() }
// First run: start at login, and (from the next login) when the phone is plugged in, even if the app was quit.
if Settings.shared.get("needsSetup") { _ = LoginItem.install(activate: false); Settings.shared.set("needsSetup", false) }
else if LoginItem.isInstalled { _ = LoginItem.install(activate: false) }   // keeps the path right if the app was moved
let model = MainActor.assumeIsolated { AppModel() }
MainActor.assumeIsolated {
    model.state = { (server.hasClient, phoneName, streaming, currentPipeline().map { "\($0.width)x\($0.height)@\($0.fps)" } ?? "starting") }
    model.snapshot = { stats.snapshot() }
    model.openOnPhone = { adb.launch() }
    model.cable = { adb.cable }
    model.phoneList = { (adb.phones.map { ($0.serial, $0.name) }, adb.active) }
    model.choosePhone = { adb.choose($0) }
    model.displayInfo = { (displayPrefs.hz, displayPrefs.scale, DisplayPrefs.hzChoices(maxHz: phoneHz), DisplayPrefs.scales.map { ($0, displayPrefs.label(native: phoneSize.0 > 0 ? phoneSize : savedSize, scale: $0)) }) }
    model.chooseDisplay = { hz, scale in
        if let hz = hz { displayPrefs.hz = hz }
        if let scale = scale { displayPrefs.scale = scale }
        if streaming && phoneSize.0 > 0 { applyDisplay() }
    }
    model.quit = { shutdown() }
}
MenuBar.run(model: model)
