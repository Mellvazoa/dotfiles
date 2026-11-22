import CoreGraphics
import Foundation

// Prevents the cursor from dwelling in the top 3px edge hot-zone where macOS
// auto-slides down the native menu bar over SketchyBar, while preserving displays stacked above.
final class MenuGuard {
    private struct DisplayEdge {
        let frame: CGRect
        let clampTop: Bool
    }

    private var edges: [DisplayEdge] = []
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let clampInset: CGFloat = 3.0
    private let reconfigCallback: CGDisplayReconfigurationCallBack = { _, _, userInfo in
        guard let userInfo else { return }
        Unmanaged<MenuGuard>.fromOpaque(userInfo).takeUnretainedValue().rebuildDisplayCache()
    }

    deinit {
        stop()
    }

    func run() {
        rebuildDisplayCache()
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(reconfigCallback, ptr)

        let mask: CGEventMask =
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue)

        guard let created = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let guardObj = Unmanaged<MenuGuard>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let t = guardObj.tap {
                        CGEvent.tapEnable(tap: t, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                guardObj.clampEventIfNeeded(event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: ptr
        ) else {
            CGDisplayRemoveReconfigurationCallback(reconfigCallback, ptr)
            fputs("menu_guard: CGEventTap unavailable (grant Accessibility permission)\n", stderr)
            exit(1)
        }

        tap = created
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        CFRunLoopRun()
        stop()
    }

    func stop() {
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRemoveReconfigurationCallback(reconfigCallback, ptr)
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), src, .commonModes)
            runLoopSource = nil
        }
        if let t = tap {
            CFMachPortInvalidate(t)
            tap = nil
        }
    }

    private func rebuildDisplayCache() {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)

        let boundsList = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        var newEdges: [DisplayEdge] = []
        newEdges.reserveCapacity(boundsList.count)
        for rect in boundsList {
            // Sample left, middle, right points just above this display edge to avoid disabling clamp on partial overlap
            let probes = [rect.minX + 12.0, rect.midX, rect.maxX - 12.0]
            let allCoveredAbove = probes.allSatisfy { px in
                let pt = CGPoint(x: px, y: rect.minY - 5.0)
                return boundsList.contains { other in other != rect && other.contains(pt) }
            }
            newEdges.append(DisplayEdge(frame: rect, clampTop: !allCoveredAbove))
        }
        edges = newEdges
    }

    private func clampEventIfNeeded(_ event: CGEvent) {
        var pt = event.location
        for edge in edges where edge.clampTop {
            let floorY = edge.frame.minY + clampInset
            if pt.x >= edge.frame.minX && pt.x < edge.frame.maxX
                && pt.y < floorY && pt.y >= edge.frame.minY - 4.0 {
                pt.y = floorY
                event.location = pt
                return
            }
        }
    }
}

MenuGuard().run()
