import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

/// macOS never lets an app switch these on by itself. What we can do: ask once (system dialog), open the exact
/// Settings page, notice the moment it is granted, and say clearly what is missing.
enum Permissions {
    /// FD_FAKE_NOSCREEN=1 pretends Screen Recording is denied (tests the message on the phone without touching real permissions).
    static var screen: Bool { ProcessInfo.processInfo.environment["FD_FAKE_NOSCREEN"] == nil && CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt (first time only; later it just returns the state).
    static func requestScreen() { _ = CGRequestScreenCaptureAccess() }
    static func requestAccessibility() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary) }

    static func openScreenSettings() { open("Privacy_ScreenCapture") }
    static func openAccessibilitySettings() { open("Privacy_Accessibility") }
    private static func open(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }

    /// Screen Recording granted while we were running only works after a restart.
    static let screenAtLaunch = CGPreflightScreenCaptureAccess()
    static var needsRestart: Bool { !screenAtLaunch && screen }

    /// Start a fresh copy of this program shortly after this one exits (same arguments), then quit.
    static func restart() -> Never {
        let args = CommandLine.arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "sleep 1; exec \(args)"]
        try? p.run()
        exit(0)
    }
}
