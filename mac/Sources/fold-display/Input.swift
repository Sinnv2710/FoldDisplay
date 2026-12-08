import Foundation
import CoreGraphics
import ApplicationServices

/// Turns phone touches into mouse events on the virtual display. Needs Accessibility permission.
final class Input {
    private let displayID: CGDirectDisplayID
    private var isDown = false

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
        if !AXIsProcessTrusted() {
            log("touch: Accessibility permission missing for this terminal app. Touch will not move the mouse until it is granted (System Settings > Privacy & Security > Accessibility).")
        }
    }

    func touch(action: UInt8, x: UInt16, y: UInt16) {
        let b = CGDisplayBounds(displayID)
        let p = CGPoint(x: b.minX + Double(x) / 65535 * b.width, y: b.minY + Double(y) / 65535 * b.height)
        let type: CGEventType
        switch action {
        case 0: type = .leftMouseDown; isDown = true
        case 1: type = isDown ? .leftMouseDragged : .mouseMoved
        default: type = .leftMouseUp; isDown = false
        }
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}
