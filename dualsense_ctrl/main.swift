import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

private func readRunningDaemonPid() -> pid_t? {
    guard let raw = try? String(contentsOfFile: ControllerEngine.pidFilePath, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
          let pid = Int32(raw), pid > 0, pid != getpid(),
          kill(pid, 0) == 0 else {
        return nil
    }
    return pid
}

private func terminateExistingInstanceIfNeeded() {
    if let oldPid = readRunningDaemonPid() {
        kill(oldPid, SIGTERM)
        for _ in 0..<25 {
            if kill(oldPid, 0) != 0 { break }
            usleep(40_000)
        }
    }
    try? "\(getpid())".write(toFile: ControllerEngine.pidFilePath, atomically: true, encoding: .utf8)
}

private func cleanupPidFileIfOwned() {
    let myPid = "\(getpid())"
    if let raw = try? String(contentsOfFile: ControllerEngine.pidFilePath, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
       raw == myPid {
        try? FileManager.default.removeItem(atPath: ControllerEngine.pidFilePath)
    }
}

private func handleCliIfRequested(_ args: [String]) -> Int32? {
    if args.contains("--help") || args.contains("-h") {
        print("""
        DualSenseCtrl — PS5 DualSense macOS controller daemon
        Usage:
          dualsense_ctrl                   Run daemon
          dualsense_ctrl --status          Print JSON status of running daemon
          dualsense_ctrl --toggle-help     Toggle on-screen Russian cheat-sheet HUD
          dualsense_ctrl --toggle-pause    Toggle Pause / Game Mode
          dualsense_ctrl --prompt-accessibility
                                           Open macOS Accessibility permission prompt
        """)
        return 0
    }

    if args.contains("--status") {
        if let pid = readRunningDaemonPid(),
           let raw = try? String(contentsOfFile: ControllerEngine.statusFilePath, encoding: .utf8) {
            print(raw)
            return pid > 0 ? 0 : 1
        }
        // These are the CLI process's grants, not a cached daemon verdict.
        let status: [String: Any] = [
            "running": false,
            "accessibilityTrusted": AXIsProcessTrusted(),
            "postEventAccess": CGPreflightPostEventAccess(),
            "appPath": Bundle.main.bundlePath,
            "lastAction": "status: daemon is not running",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            print(json)
        }
        return 1
    }

    if args.contains("--toggle-help") {
        guard let pid = readRunningDaemonPid() else {
            fputs("dualsense_ctrl daemon is not running\n", stderr)
            return 1
        }
        kill(pid, SIGUSR1)
        return 0
    }

    if args.contains("--toggle-pause") {
        guard let pid = readRunningDaemonPid() else {
            fputs("dualsense_ctrl daemon is not running\n", stderr)
            return 1
        }
        kill(pid, SIGUSR2)
        return 0
    }

    if args.contains("--prompt-accessibility") {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        let trusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if !trusted {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]
            do {
                try open.run()
                open.waitUntilExit()
                if open.terminationStatus != 0 { return open.terminationStatus }
            } catch {
                fputs("Unable to open Accessibility settings: \(error)\n", stderr)
                return 1
            }
        }
        print("AXIsProcessTrusted: \(trusted)")
        return 0
    }

    return nil
}

if let exitCode = handleCliIfRequested(CommandLine.arguments) {
    exit(exitCode)
}

terminateExistingInstanceIfNeeded()

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let engine = ControllerEngine()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupSignalHandlers()
        // Once per daemon launch, including the first LaunchAgent startup; never from the poll loop.
        if !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        engine.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.shutdown()
        cleanupPidFileIfOwned()
    }

    private func setupSignalHandlers() {
        signal(SIGPIPE, SIG_IGN)
        let sigs: [(Int32, () -> Void)] = [
            (SIGTERM, { [weak self] in self?.gracefulExit() }),
            (SIGINT,  { [weak self] in self?.gracefulExit() }),
            (SIGUSR1, { [weak self] in self?.engine.toggleCheatSheetFromSignal() }),
            (SIGUSR2, { [weak self] in self?.engine.togglePauseFromSignal() }),
        ]
        for (sig, handler) in sigs {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler(handler: handler)
            src.resume()
            signalSources.append(src)
        }
    }

    private func gracefulExit() {
        engine.shutdown()
        cleanupPidFileIfOwned()
        NSApp.terminate(nil)
    }
}

let delegate = AppDelegate()
app.delegate = delegate
app.run()
