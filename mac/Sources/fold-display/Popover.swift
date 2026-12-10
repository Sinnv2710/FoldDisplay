import SwiftUI
import AppKit

/// Everything the popover shows. Refreshed once a second and when it opens.
@MainActor
final class AppModel: ObservableObject {
    @Published var connected = false
    @Published var streaming = false
    @Published var phone = ""
    @Published var size = ""
    @Published var e2e = 0.0
    @Published var fps = 0
    @Published var history: [Double] = []
    @Published var clipboard = Settings.shared.clipboard
    @Published var touch = Settings.shared.touch
    @Published var login = LoginItem.isInstalled
    @Published var pins: [String] = PinRules.current()
    @Published var screenOK = Permissions.screen
    @Published var axOK = Permissions.accessibility
    @Published var restartNeeded = Permissions.needsRestart
    @Published var hz = 60
    @Published var mbps = 25
    @Published var scale = 100
    @Published var hzChoices: [Int] = [30, 60]
    @Published var sizes: [(Int, String)] = []

    var state: () -> (connected: Bool, phone: String, streaming: Bool, size: String) = { (false, "", false, "") }
    var snapshot: () -> (fps: Int, e2e: Double, history: [Double]) = { (0, 0, []) }
    var openOnPhone: () -> Void = {}
    var cable: () -> String = { "" }
    @Published var cableState = ""
    @Published var phones: [(serial: String, name: String)] = []
    @Published var activePhone: String? = nil
    var phoneList: () -> ([(serial: String, name: String)], String?) = { ([], nil) }
    var choosePhone: (String) -> Void = { _ in }
    var displayInfo: () -> (hz: Int, scale: Int, hzChoices: [Int], sizes: [(Int, String)]) = { (60, 100, [30, 60], []) }
    var chooseDisplay: (Int?, Int?) -> Void = { _, _ in }
    var quit: () -> Void = {}

    func refresh() {
        let s = state(); connected = s.connected; phone = s.phone; streaming = s.streaming; size = s.size
        let m = snapshot(); fps = m.fps; e2e = m.e2e; history = m.history
        cableState = cable(); let pl = phoneList(); phones = pl.0; activePhone = pl.1; let d = displayInfo(); mbps = displayPrefs.mbps; hz = d.hz; scale = d.scale; hzChoices = d.hzChoices; sizes = d.sizes
        screenOK = Permissions.screen; axOK = Permissions.accessibility; restartNeeded = Permissions.needsRestart
        clipboard = Settings.shared.clipboard; touch = Settings.shared.touch; login = LoginItem.isInstalled; pins = PinRules.current()
    }

    func setHz(_ v: Int) { hz = v; chooseDisplay(v, nil) }
    func setScale(_ v: Int) { scale = v; chooseDisplay(nil, v) }
    func setQuality(_ v: Int) { mbps = v; displayPrefs.mbps = v; chooseDisplay(nil, nil) }
    func setClipboard(_ on: Bool) { Settings.shared.clipboard = on; clipboard = on }
    func setTouch(_ on: Bool) { Settings.shared.touch = on; touch = on }
    func setLogin(_ on: Bool) { _ = on ? LoginItem.install(activate: false) : LoginItem.uninstall(activate: false); login = LoginItem.isInstalled }
    func addPin(_ n: String) { PinRules.add(n); pins = PinRules.current() }
    func removePin(_ n: String) { PinRules.remove(n); pins = PinRules.current() }

    /// Running apps that are not pinned yet.
    var pinnable: [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.localizedName }
            .filter { n in !pins.contains { $0.caseInsensitiveCompare(n) == .orderedSame } && n != "FoldDisplay" }.sorted()
    }
}

private extension Color {
    static let ink = Color(red: 0.07, green: 0.09, blue: 0.12)
    static let card = Color.white.opacity(0.06)
    static let accent = Color(red: 0.37, green: 0.92, blue: 0.83)
    static let muted = Color(red: 0.54, green: 0.60, blue: 0.66)
}

struct Spark: View {
    let values: [Double]
    var body: some View {
        GeometryReader { g in
            let v = values.count >= 2 ? values : [0, 0]
            let lo = max(0, (v.min() ?? 0) - 4), hi = (v.max() ?? 1) + 4
            let pts = v.enumerated().map { CGPoint(x: g.size.width * CGFloat($0.offset) / CGFloat(v.count - 1), y: g.size.height * (1 - CGFloat(($0.element - lo) / max(hi - lo, 1)))) }
            ZStack {
                Path { p in p.move(to: CGPoint(x: 0, y: g.size.height)); pts.forEach { p.addLine(to: $0) }; p.addLine(to: CGPoint(x: g.size.width, y: g.size.height)); p.closeSubpath() }
                    .fill(LinearGradient(colors: [Color.accent.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
                Path { p in p.move(to: pts[0]); pts.dropFirst().forEach { p.addLine(to: $0) } }.stroke(Color.accent, lineWidth: 1.4)
            }
        }
    }
}

struct Chip: View {
    let text: String; let on: Bool
    var body: some View {
        HStack(spacing: 5) {
            if on { Circle().fill(Color.accent).frame(width: 6, height: 6) }
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(on ? Color.accent : Color.muted)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(Capsule().fill(Color.card))
        .overlay(Capsule().stroke(on ? Color.accent.opacity(0.35) : Color.white.opacity(0.1)))
    }
}

struct Pick: View {
    let text: String; let on: Bool; let tap: () -> Void
    var body: some View {
        Button(action: tap) { Text(text).font(.system(size: 11, weight: on ? .semibold : .regular)) }
            .buttonStyle(.plain).foregroundStyle(on ? Color.ink : Color.white.opacity(0.85))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(on ? Color.accent : Color.white.opacity(0.1)))
    }
}

struct ToggleRow: View {
    let title: String; let on: Bool; let set: (Bool) -> Void
    var body: some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer()
            Capsule().fill(on ? Color.accent : Color.white.opacity(0.2)).frame(width: 34, height: 20)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? Color.ink : Color.white).frame(width: 16, height: 16).padding(2) }
                .animation(.easeOut(duration: 0.12), value: on)
                .onTapGesture { set(!on) }
        }
        .padding(.vertical, 7)
        Divider().overlay(Color.white.opacity(0.07))
    }
}

struct PermissionRow: View {
    let title: String; let why: String; let ok: Bool; let grant: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? Color.accent : Color(red: 0.98, green: 0.75, blue: 0.14))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(ok ? "Allowed" : why).font(.system(size: 11)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !ok { Button("Grant", action: grant).buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink).padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(Color.accent)) }
        }
    }
}

struct PermissionsCard: View {
    @ObservedObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Two permissions to allow").font(.system(size: 12, weight: .semibold))
            PermissionRow(title: "Screen Recording", why: "Needed to send the second display to the phone.", ok: m.screenOK) { Permissions.requestScreen(); Permissions.openScreenSettings() }
            PermissionRow(title: "Accessibility", why: "Needed for touch, scroll and pinned apps.", ok: m.axOK) { Permissions.requestAccessibility(); Permissions.openAccessibilitySettings() }
            if m.restartNeeded {
                HStack { Text("Screen Recording was just allowed. Restart to use it.").font(.system(size: 11)).foregroundStyle(Color.muted); Spacer()
                    Button("Restart") { Permissions.restart() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink).padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(Color.accent)) }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.98, green: 0.75, blue: 0.14).opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.98, green: 0.75, blue: 0.14).opacity(0.3)))
    }
}

struct PopoverView: View {
    /// "85%  ·  1856×1672", or just "85%" while the phone's size is not known yet.
    static func sizeText(_ s: (Int, String)) -> String { s.1 == "\(s.0)%" ? s.1 : "\(s.0)%  ·  \(s.1)" }
    @ObservedObject var m: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FoldDisplay").font(.system(size: 15, weight: .semibold))
                Spacer()
                Chip(text: m.streaming ? "Streaming" : (m.connected ? "Ready" : "Idle"), on: m.connected)
            }
            if !(m.screenOK && m.axOK) || m.restartNeeded { PermissionsCard(m: m) }
            if m.phones.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Phones plugged in").font(.system(size: 11)).foregroundStyle(Color.muted)
                    ForEach(m.phones, id: \.serial) { p in
                        Button { m.choosePhone(p.serial) } label: {
                            HStack {
                                Image(systemName: m.activePhone == p.serial ? "checkmark.circle.fill" : "circle").foregroundStyle(m.activePhone == p.serial ? Color.accent : Color.muted)
                                Text(p.name).font(.system(size: 12))
                                Text(p.serial).font(.system(size: 10)).foregroundStyle(Color.muted)
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if m.activePhone == nil { Text("Pick the phone to use. FoldDisplay installs and opens itself there.").font(.system(size: 11)).foregroundStyle(Color.muted) }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.card))
            }
            if m.connected {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(m.phone.isEmpty ? "Phone" : m.phone).font(.system(size: 13, weight: .medium))
                        Spacer()
                        if m.streaming { Text(String(format: "%.0f ms", m.e2e)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accent) }
                    }
                    Text(m.streaming ? "USB-C · \(m.size) · \(m.fps) fps" : "USB-C · press Connect display on the phone").font(.system(size: 11)).foregroundStyle(Color.muted)
                    if m.streaming { Spark(values: m.history).frame(height: 30).padding(.top, 4) }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.card))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.cableState == "" ? "No phone yet" : (m.cableState == "ready" ? "Phone plugged in" : "Phone plugged in, but not allowed")).font(.system(size: 13, weight: .medium))
                    Text(m.cableState == "unauthorized" ? "Look at the phone: tap Allow on the \"Allow USB debugging?\" prompt (tick Always allow)."
                         : (m.cableState == "offline" ? "The phone is not answering. Unplug it, plug it in again and unlock it."
                         : (m.cableState == "ready" ? "Open FoldDisplay on the phone and press Connect display, or use Open on phone below."
                         : "Plug in the Fold with the cable. If it never shows up, turn on USB debugging on the phone: Settings, About phone, tap Build number 7 times, then Developer options, USB debugging."))).font(.system(size: 11)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.card))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Refresh rate").font(.system(size: 11)).foregroundStyle(Color.muted)
                HStack(spacing: 6) { ForEach(m.hzChoices, id: \.self) { v in Pick(text: "\(v) Hz", on: m.hz == v) { m.setHz(v) } }; Spacer() }
                Text("Quality (video bitrate)").font(.system(size: 11)).foregroundStyle(Color.muted).padding(.top, 2)
                HStack(spacing: 6) { ForEach(DisplayPrefs.qualities, id: \.self) { v in Pick(text: v == 25 ? "Standard" : (v == 50 ? "High" : "Max"), on: m.mbps == v) { m.setQuality(v) } }; Spacer() }
                Text("Resolution").font(.system(size: 11)).foregroundStyle(Color.muted).padding(.top, 2)
                if m.sizes.isEmpty { Text("Connect the phone to see the sizes.").font(.system(size: 11)).foregroundStyle(Color.muted) }
                else {
                    Menu {
                        ForEach(m.sizes, id: \.0) { s in Button((m.scale == s.0 ? "✓ " : "") + Self.sizeText(s)) { m.setScale(s.0) } }
                    } label: {
                        HStack { Text(m.sizes.first { $0.0 == m.scale }.map { Self.sizeText($0) } ?? "\(m.scale)%").font(.system(size: 12)).foregroundStyle(Color(white: 0.93)); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Color.muted) }
                            .padding(.horizontal, 10).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                }
            }

            VStack(spacing: 0) {
                Divider().overlay(Color.white.opacity(0.07))
                ToggleRow(title: "Clipboard sync", on: m.clipboard, set: m.setClipboard)
                ToggleRow(title: "Touch input", on: m.touch, set: m.setTouch)
                ToggleRow(title: "Start at login", on: m.login, set: m.setLogin)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Pinned to the Fold").font(.system(size: 11)).foregroundStyle(Color.muted)
                FlowRow(items: m.pins, remove: m.removePin, candidates: m.pinnable, add: m.addPin)
            }

            HStack {
                Button("Open on phone") { m.openOnPhone() }.buttonStyle(.plain).foregroundStyle(Color.muted)
                Spacer()
                Button("Quit") { m.quit() }.buttonStyle(.plain).foregroundStyle(Color.muted)
            }
            .font(.system(size: 12)).padding(.top, 2)
        }
        .padding(14)
        .frame(width: 310)
        .foregroundStyle(Color(white: 0.93))
        .background(Color.ink)
        .preferredColorScheme(.dark)
    }
}

/// Chips with an x to remove, and a "+ add" menu listing the running apps.
struct FlowRow: View {
    let items: [String]; let remove: (String) -> Void; let candidates: [String]; let add: (String) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { n in
                Button { remove(n) } label: { Text(n + "  ×").font(.system(size: 11)) }
                    .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
            }
            Menu {
                if candidates.isEmpty { Text("No other apps are open") }
                ForEach(candidates, id: \.self) { n in Button(n) { add(n) } }
            } label: { Text("+ add").font(.system(size: 11)).foregroundStyle(Color.accent) }
            .menuStyle(.borderlessButton).fixedSize()
            Spacer()
        }
    }
}

/// `fold-display --render-popover out.png [streaming|ready|idle]`: draws the popover with sample data, no screen capture.
@MainActor
func renderPopover(to path: String, state: String) -> Int32 {
    let m = AppModel()
    m.connected = state != "idle"; m.streaming = state == "streaming"
    m.hz = 120; m.scale = 100; m.hzChoices = [30, 60, 90, 120]; m.sizes = [(100, "2184×1968"), (85, "1856×1672"), (75, "1638×1476"), (66, "1441×1298"), (50, "1092×984")]
    m.phone = "SM-F966U1"; m.size = "2184x1968"; m.fps = 60; m.e2e = 21.4
    var h: [Double] = []
    for i in 0..<60 { let wave: Double = 3.0 * sin(Double(i) / 4.0); let jitter: Double = Double((i * 7) % 5); h.append(21.0 + wave + jitter) }
    m.history = h
    m.pins = ["Signal", "Terminal"]; m.login = state == "streaming"
    m.screenOK = state != "perm"; m.axOK = state == "streaming"; m.restartNeeded = false
    _ = NSApplication.shared
    let host = NSHostingView(rootView: PopoverView(m: m))
    let size = host.fittingSize
    let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    win.appearance = NSAppearance(named: .darkAqua); win.contentView = host
    host.frame = NSRect(origin: .zero, size: size); host.layoutSubtreeIfNeeded(); win.displayIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
    do { try png.write(to: URL(fileURLWithPath: path)); print("wrote \(path)"); return 0 } catch { return 1 }
}
