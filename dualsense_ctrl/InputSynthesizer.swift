import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum KeyCode: CGKeyCode {
    case `return` = 0x24
    case tab = 0x30
    case space = 0x31
    case escape = 0x35
    case t = 0x11
    case w = 0x0D
    case q = 0x0C
    case leftArrow = 0x7B
    case rightArrow = 0x7C
    case downArrow = 0x7D
    case upArrow = 0x7E
}

enum LeftClickOwner: Equatable {
    case r2
    case cross
}

struct InputPermissionStatus: Equatable {
    let accessibilityTrusted: Bool
    let postEventAccess: Bool

    var canSynthesizeInput: Bool { accessibilityTrusted && postEventAccess }
}

final class InputSynthesizer {
    private let diagnostics: ActionDiagnostics

    init(diagnostics: ActionDiagnostics = ActionDiagnostics()) {
        self.diagnostics = diagnostics
    }

    private let eventSource = CGEventSource(stateID: .hidSystemState)

    private var cursorAccumX: Double = 0
    private var cursorAccumY: Double = 0
    private var scrollAccumX: Double = 0
    private var scrollAccumY: Double = 0

    private var leftButtonOwner: LeftClickOwner?
    private var pendingLeftMouseRelease = false
    private var activeClickState: Int64 = 1
    private var lastClickTime: TimeInterval = 0
    private var lastClickPoint: CGPoint = .zero

    // Counts attempts blocked by either permission preflight, not OS event rejection.
    private(set) var blockedByAccessibilityCount: UInt64 = 0

    var isLeftMouseDown: Bool { leftButtonOwner != nil }

    func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
            let options = [key: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    func permissionStatus() -> InputPermissionStatus {
        // Evaluate both APIs independently; do not short-circuit the post-event check.
        let trusted = isAccessibilityTrusted()
        let postAccess = CGPreflightPostEventAccess()
        return InputPermissionStatus(accessibilityTrusted: trusted, postEventAccess: postAccess)
    }

    private func canSynthesizeInput(_ action: String) -> Bool {
        let status = permissionStatus()
        guard status.canSynthesizeInput else {
            blockedByAccessibilityCount += 1
            diagnostics.record("\(action): blocked (accessibilityTrusted=\(status.accessibilityTrusted), postEventAccess=\(status.postEventAccess))")
            return false
        }
        diagnostics.record("\(action): permitted")
        return true
    }

    /// Radial deadzone remapping followed by a response curve and optional fine speed.
    static func responseSpeed(magnitude: Double, deadzone: Double, exponent: Double,
                              maxSpeed: Double, speedMultiplier: Double = 1) -> Double {
        guard magnitude > deadzone, deadzone >= 0, deadzone < 1 else { return 0 }
        let normalized = min(max((magnitude - deadzone) / (1 - deadzone), 0), 1)
        return maxSpeed * pow(normalized, exponent) * speedMultiplier
    }

    func currentCursorLocation() -> CGPoint {
        if let loc = CGEvent(source: nil)?.location {
            return loc
        }
        return .zero
    }

    func moveCursor(dx: Double, dy: Double) {
        guard canSynthesizeInput("moveCursor") else { return }

        cursorAccumX += dx
        cursorAccumY += dy

        let intX = Int(cursorAccumX.rounded(.towardZero))
        let intY = Int(cursorAccumY.rounded(.towardZero))
        guard intX != 0 || intY != 0 else { return }

        cursorAccumX -= Double(intX)
        cursorAccumY -= Double(intY)

        let current = currentCursorLocation()
        let rawTarget = CGPoint(x: current.x + Double(intX), y: current.y + Double(intY))
        let clamped = clampToActiveDisplays(candidate: rawTarget, fallbackOrigin: current)

        let eventType: CGEventType = isLeftMouseDown ? .leftMouseDragged : .mouseMoved
        guard let ev = CGEvent(
            mouseEventSource: eventSource,
            mouseType: eventType,
            mouseCursorPosition: clamped,
            mouseButton: .left
        ) else { return }

        if isLeftMouseDown {
            ev.setIntegerValueField(.mouseEventClickState, value: activeClickState)
        }
        ev.post(tap: .cghidEventTap)
    }

    func pressLeftMouse(owner: LeftClickOwner) {
        guard canSynthesizeInput("pressLeftMouse"), leftButtonOwner == nil else { return }
        if pendingLeftMouseRelease {
            releaseLeftMouseIfDown()
        }

        let now = ProcessInfo.processInfo.systemUptime
        let pt = currentCursorLocation()
        let dist = hypot(pt.x - lastClickPoint.x, pt.y - lastClickPoint.y)

        if now - lastClickTime <= NSEvent.doubleClickInterval && dist <= 6.0 {
            activeClickState = min(activeClickState + 1, 3)
        } else {
            activeClickState = 1
        }
        lastClickTime = now
        lastClickPoint = pt
        leftButtonOwner = owner

        guard let down = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .leftMouseDown,
            mouseCursorPosition: pt,
            mouseButton: .left
        ) else {
            leftButtonOwner = nil
            return
        }
        down.setIntegerValueField(.mouseEventClickState, value: activeClickState)
        down.post(tap: .cghidEventTap)
    }

    func releaseLeftMouse(owner: LeftClickOwner) {
        guard leftButtonOwner == owner else { return }
        releaseLeftMouseIfDown()
    }

    func flushPendingMouseReleaseIfNeeded() {
        if pendingLeftMouseRelease {
            releaseLeftMouseIfDown()
        }
    }

    func releaseLeftMouseIfDown() {
        guard leftButtonOwner != nil || pendingLeftMouseRelease else { return }
        leftButtonOwner = nil

        guard canSynthesizeInput("releaseLeftMouseIfDown") else {
            pendingLeftMouseRelease = true
            return
        }

        let clickState = activeClickState
        let pt = currentCursorLocation()
        guard let up = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .leftMouseUp,
            mouseCursorPosition: pt,
            mouseButton: .left
        ) else {
            pendingLeftMouseRelease = true
            return
        }
        up.setIntegerValueField(.mouseEventClickState, value: clickState)
        up.post(tap: .cghidEventTap)
        pendingLeftMouseRelease = false
    }

    func rightClick() {
        guard canSynthesizeInput("rightClick") else { return }
        let pt = currentCursorLocation()
        guard let down = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .rightMouseDown,
            mouseCursorPosition: pt,
            mouseButton: .right
        ),
        let up = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .rightMouseUp,
            mouseCursorPosition: pt,
            mouseButton: .right
        ) else { return }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    func middleClick() {
        guard canSynthesizeInput("middleClick") else { return }
        let pt = currentCursorLocation()
        guard let down = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .otherMouseDown,
            mouseCursorPosition: pt,
            mouseButton: .center
        ),
        let up = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .otherMouseUp,
            mouseCursorPosition: pt,
            mouseButton: .center
        ) else { return }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    func scroll(dx: Double, dy: Double) {
        guard canSynthesizeInput("scroll") else { return }

        scrollAccumX += dx
        scrollAccumY += dy

        let stepX = Int32(scrollAccumX.rounded(.towardZero))
        let stepY = Int32(scrollAccumY.rounded(.towardZero))
        guard stepX != 0 || stepY != 0 else { return }

        scrollAccumX -= Double(stepX)
        scrollAccumY -= Double(stepY)

        guard let ev = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: stepY,
            wheel2: -stepX,
            wheel3: 0
        ) else { return }
        ev.post(tap: .cghidEventTap)
    }

    func sendKey(_ key: KeyCode, flags: CGEventFlags = []) {
        guard canSynthesizeInput("sendKey") else { return }
        guard let down = CGEvent(keyboardEventSource: eventSource, virtualKey: key.rawValue, keyDown: true),
              let up = CGEvent(keyboardEventSource: eventSource, virtualKey: key.rawValue, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    func resetAccumulators() {
        cursorAccumX = 0
        cursorAccumY = 0
        scrollAccumX = 0
        scrollAccumY = 0
    }

    private func clampToActiveDisplays(candidate: CGPoint, fallbackOrigin: CGPoint) -> CGPoint {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return candidate
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return candidate
        }

        let bounds = displays.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
        return Self.clampToDisplayBounds(candidate: candidate, fallbackOrigin: fallbackOrigin, bounds: bounds)
    }

    /// Bounds are in Quartz coordinates (including negative origins), never NSScreen coordinates.
    static func clampToDisplayBounds(candidate: CGPoint, fallbackOrigin: CGPoint, bounds: [CGRect]) -> CGPoint {
        guard !bounds.isEmpty else { return candidate }
        if bounds.contains(where: { $0.contains(candidate) }) {
            return candidate
        }

        // Clamp against the display containing the current cursor (or primary display)
        let anchor = bounds.first(where: { $0.contains(fallbackOrigin) }) ?? bounds[0]
        let clampedX = min(max(candidate.x, anchor.minX), anchor.maxX - 1)
        let clampedY = min(max(candidate.y, anchor.minY), anchor.maxY - 1)
        return CGPoint(x: clampedX, y: clampedY)
    }
}
