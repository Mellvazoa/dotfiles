import AppKit
import QuartzCore

private let pidFilePath = "/tmp/bar_popup.pid"
private let modeFilePath = "/tmp/bar_popup.mode"

func parseArgs() -> (mode: BarPopupMode, anchorX: CGFloat?) {
    var mode: BarPopupMode = .cpu
    var anchorX: CGFloat? = nil
    let args = CommandLine.arguments
    var i = 1
    while i < args.count {
        let a = args[i]
        if a == "--mode", i + 1 < args.count, let m = BarPopupMode(rawValue: args[i + 1].lowercased()) {
            mode = m
            i += 2
        } else if a == "--anchor-x", i + 1 < args.count, let v = Double(args[i + 1]) {
            anchorX = CGFloat(v)
            i += 2
        } else {
            i += 1
        }
    }
    return (mode, anchorX)
}

func handleExistingInstance(requestedMode: BarPopupMode) -> Bool {
    let myPid = getpid()
    guard let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
          let oldPid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          oldPid > 0, oldPid != myPid,
          kill(oldPid, 0) == 0 else {
        return false
    }

    let runningMode = (try? String(contentsOfFile: modeFilePath, encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    kill(oldPid, SIGUSR1)

    if runningMode == requestedMode.rawValue {
        // Same bar button clicked again -> toggle off cleanly
        return true
    }

    // Different bar item clicked while previous popup was open -> switch smoothly
    usleep(35_000)
    return false
}

func writePidAndMode(_ mode: BarPopupMode) {
    try? "\(getpid())".write(toFile: pidFilePath, atomically: true, encoding: .utf8)
    try? mode.rawValue.write(toFile: modeFilePath, atomically: true, encoding: .utf8)
}

func cleanupStateFiles() {
    let myPid = "\(getpid())"
    if let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
       raw.trimmingCharacters(in: .whitespacesAndNewlines) == myPid {
        try? FileManager.default.removeItem(atPath: pidFilePath)
        try? FileManager.default.removeItem(atPath: modeFilePath)
    }
}

final class BarPopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class BarPopupAppDelegate: NSObject, NSApplicationDelegate {
    private let mode: BarPopupMode
    private let anchorX: CGFloat?
    private var panel: BarPopupPanel!
    private var popupView: BarPopupView!
    private var sig1Source: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?
    private var globalMouseMonitor: Any?
    private var isClosing = false

    init(mode: BarPopupMode, anchorX: CGFloat?) {
        self.mode = mode
        self.anchorX = anchorX
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGUSR1, SIG_IGN)
        let s1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        s1.setEventHandler { [weak self] in self?.closeAndExit() }
        s1.resume()
        sig1Source = s1

        signal(SIGTERM, SIG_IGN)
        let st = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        st.setEventHandler { [weak self] in self?.closeAndExit() }
        st.resume()
        sigTermSource = st

        writePidAndMode(mode)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]

        let size = mode.preferredSize
        let x: CGFloat
        let y: CGFloat
        if mode == .theme || mode == .opacity {
            x = screen.frame.midX - size.width / 2.0
            y = screen.frame.midY - size.height / 2.0 + 30
        } else {
            let cx = anchorX ?? (screen.frame.maxX - 240)
            x = min(max(screen.frame.minX + 10, cx - size.width / 2.0), screen.frame.maxX - size.width - 12)
            y = screen.frame.maxY - 45 - size.height
        }

        panel = BarPopupPanel(
            contentRect: NSRect(x: x, y: y, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: BarTheme.load().isDark ? .darkAqua : .aqua)
        panel.hasShadow = true
        panel.level = .statusBar + 5
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.alphaValue = 0.90

        popupView = BarPopupView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height), mode: mode)
        popupView.onRequestClose = { [weak self] in self?.closeAndExit() }
        panel.contentView = popupView

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(popupView)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.08
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, !self.isClosing else { return }
            let loc = NSEvent.mouseLocation
            if self.panel.frame.contains(loc) { return }
            // Allow clicks inside top bar islands to cleanly switch/toggle via their own handlers
            if loc.y >= screen.frame.maxY - 46 { return }
            self.closeAndExit()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        closeAndExit()
    }

    func closeAndExit() {
        guard !isClosing else { return }
        isClosing = true
        popupView?.stopTimers()
        if let mon = globalMouseMonitor {
            NSEvent.removeMonitor(mon)
            globalMouseMonitor = nil
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.07
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            cleanupStateFiles()
            NSApp.terminate(nil)
        })
    }
}

let parsed = parseArgs()
if handleExistingInstance(requestedMode: parsed.mode) {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = BarPopupAppDelegate(mode: parsed.mode, anchorX: parsed.anchorX)
app.delegate = delegate
app.run()
