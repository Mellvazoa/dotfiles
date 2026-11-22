import AppKit
import QuartzCore

private let pidFilePath = "/tmp/arona_control.pid"

func toggleExistingInstanceIfRunning() -> Bool {
    let myPid = getpid()
    guard let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
          let oldPid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          oldPid > 0, oldPid != myPid else {
        return false
    }
    if kill(oldPid, 0) == 0 {
        kill(oldPid, SIGUSR1)
        return true
    }
    return false
}

func writePidFile() {
    try? "\(getpid())".write(toFile: pidFilePath, atomically: true, encoding: .utf8)
}

func cleanupPidFile() {
    let myPid = "\(getpid())"
    if let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
       raw.trimmingCharacters(in: .whitespacesAndNewlines) == myPid {
        try? FileManager.default.removeItem(atPath: pidFilePath)
    }
}

final class HubPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class HubAppDelegate: NSObject, NSApplicationDelegate {
    private var panel: HubPanel!
    private var hubView: ControlHubView!
    private var sig1Source: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?
    private var globalMouseMonitor: Any?
    private var isClosing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGUSR1, SIG_IGN)
        let s1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        s1.setEventHandler { [weak self] in
            self?.closeAndExit()
        }
        s1.resume()
        sig1Source = s1

        signal(SIGTERM, SIG_IGN)
        let st = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        st.setEventHandler { [weak self] in
            self?.closeAndExit()
        }
        st.resume()
        sigTermSource = st

        writePidFile()

        let parsed = Self.parseArgs()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]

        let width: CGFloat = 368
        let height: CGFloat = 456

        // Anchor directly below SketchyBar's Wi-Fi island when given --anchor-x or queried
        let defaultAnchorRight = screen.frame.maxX - 310
        let centerAnchorX = parsed.anchorX ?? defaultAnchorRight
        let rawX = centerAnchorX - width / 2.0
        let x = min(max(screen.frame.minX + 10, rawX), screen.frame.maxX - width - 12)
        let y = screen.frame.maxY - 45 - height

        panel = HubPanel(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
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

        hubView = ControlHubView(frame: NSRect(x: 0, y: 0, width: width, height: height), initialTab: parsed.tab)
        hubView.onRequestClose = { [weak self] in
            self?.closeAndExit()
        }
        panel.contentView = hubView

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        hubView.focusInitialField()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.08
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, !self.isClosing else { return }
            let loc = NSEvent.mouseLocation
            if self.panel.frame.contains(loc) { return }
            // Keep clicking Wi-Fi island pill handled cleanly by SketchyBar toggle
            let barHitRect = NSRect(x: x, y: screen.frame.maxY - 46, width: width, height: 46)
            if barHitRect.contains(loc) { return }
            self.closeAndExit()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        closeAndExit()
    }

    func closeAndExit() {
        guard !isClosing else { return }
        isClosing = true
        if let mon = globalMouseMonitor {
            NSEvent.removeMonitor(mon)
            globalMouseMonitor = nil
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            cleanupPidFile()
            NSApp.terminate(nil)
        })
    }

    private static func parseArgs() -> (tab: HubTab, anchorX: CGFloat?) {
        var tab: HubTab = .wifi
        var anchorX: CGFloat? = nil
        let args = CommandLine.arguments
        var i = 1
        while i < args.count {
            let a = args[i]
            if a == "--tab", i + 1 < args.count {
                switch args[i + 1].lowercased() {
                case "bt", "bluetooth": tab = .bluetooth
                case "ad", "airdrop": tab = .airdrop
                default: tab = .wifi
                }
                i += 2
            } else if a == "--anchor-x", i + 1 < args.count, let v = Double(args[i + 1]) {
                anchorX = CGFloat(v)
                i += 2
            } else {
                i += 1
            }
        }
        return (tab, anchorX)
    }
}

if toggleExistingInstanceIfRunning() {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = HubAppDelegate()
app.delegate = delegate
app.run()
