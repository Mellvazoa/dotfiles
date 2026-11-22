import AppKit
import Darwin
import Foundation

final class SystemActions {
    private let diagnostics: ActionDiagnostics

    init(diagnostics: ActionDiagnostics = ActionDiagnostics()) {
        self.diagnostics = diagnostics
    }

    private func logFailure(_ message: String) {
        diagnostics.record(message)
        fputs("DualSenseCtrl: \(message)\n", stderr)
    }

    private func observeExit(_ proc: Process, command: String) {
        proc.terminationHandler = { [weak self] process in
            if process.terminationStatus != 0 {
                self?.logFailure("\(command): exited \(process.terminationStatus) (reason \(process.terminationReason.rawValue))")
            }
        }
    }

    private let home = NSHomeDirectory()
    private let dotfilesDir = "/Users/new/Documents/Antigravity/waybar"
    private let actionQueue = DispatchQueue(label: "com.mellvazoa.dualsense.actions", qos: .userInitiated)
    private let userName: String = NSUserName()

    private var launcherProcess: Process?
    private let processLock = NSLock()
    private var cachedModalCheckTime: TimeInterval = 0
    private var cachedChooseRunning: Bool = false

    private lazy var childEnvironment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let extra = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
            "\(home)/.local/bin",
        ]
        let current = env["PATH"] ?? ""
        let parts = current.split(separator: ":").map(String.init)
        let merged = (extra + parts).reduce(into: [String]()) { acc, item in
            if !item.isEmpty && !acc.contains(item) { acc.append(item) }
        }
        env["PATH"] = merged.joined(separator: ":")
        env["HOME"] = home
        return env
    }()

    func isModalMenuActive() -> Bool {
        if let appName = NSWorkspace.shared.frontmostApplication?.localizedName {
            let modals = ["choose", "powermenu", "wallpaper_gallery", "calendar_popup"]
            if modals.contains(where: { appName.localizedCaseInsensitiveContains($0) }) {
                return true
            }
        }
        processLock.lock()
        let tracked = launcherProcess?.isRunning == true
        processLock.unlock()
        if tracked {
            return true
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - cachedModalCheckTime > 0.12 {
            cachedModalCheckTime = now
            cachedChooseRunning = isProcessRunning(exactName: "choose")
        }
        return cachedChooseRunning
    }

    func toggleLauncher(onToast: @escaping (String) -> Void) {
        actionQueue.async { [weak self] in
            guard let self else { return }
            self.processLock.lock()
            let tracked = self.launcherProcess
            self.processLock.unlock()

            if let tracked, tracked.isRunning {
                self.killChooseProcesses()
                onToast("Лаунчер закрыт")
                return
            }
            if self.isProcessRunning(exactName: "choose") {
                self.killChooseProcesses()
                onToast("Лаунчер закрыт")
                return
            }

            let launcherPath = "\(self.home)/.config/rofi/launcher.py"
            guard FileManager.default.isExecutableFile(atPath: launcherPath) || FileManager.default.fileExists(atPath: launcherPath) else {
                self.logFailure("toggleLauncher: missing \(launcherPath)")
                onToast("Лаунчер не найден")
                return
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["python3", launcherPath]
            proc.environment = self.childEnvironment
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.standardError
            proc.terminationHandler = { [weak self] process in
                guard let self else { return }
                if process.terminationStatus != 0 {
                    self.logFailure("toggleLauncher: exited \(process.terminationStatus)")
                }
                self.processLock.lock()
                if self.launcherProcess === process {
                    self.launcherProcess = nil
                }
                self.processLock.unlock()
            }

            do {
                self.diagnostics.record("toggleLauncher: starting \(launcherPath)")
                // Hold the lock through run/assignment so a fast exit cannot leave stale tracking.
                self.processLock.lock()
                defer { self.processLock.unlock() }
                try proc.run()
                self.launcherProcess = proc
            } catch {
                self.logFailure("toggleLauncher: spawn failed: \(error)")
                onToast("Ошибка запуска лаунчера")
            }
        }
    }

    func focusWindow(_ direction: String) {
        actionQueue.async { [weak self] in
            self?.sendYabai("window", "--focus", direction)
        }
    }

    func focusSpace(delta: Int, onToast: @escaping (String) -> Void) {
        actionQueue.async { [weak self] in
            guard let self else { return }
            guard let raw = self.sendYabai("query", "--spaces", "--display"),
                  let data = raw.data(using: .utf8),
                  let spaces = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  !spaces.isEmpty else {
                return
            }
            let sorted = spaces.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
            guard let curPos = sorted.firstIndex(where: { ($0["has-focus"] as? Bool) == true }) else {
                return
            }
            let nextPos = (curPos + delta + sorted.count) % sorted.count
            if let idx = sorted[nextPos]["index"] as? Int {
                self.sendYabai("space", "--focus", "\(idx)")
                onToast("Рабочий стол \(idx)")
            }
        }
    }

    func smartZoom(onToast: @escaping (String) -> Void) {
        spawnNonBlocking("/usr/bin/env", ["python3", "\(home)/.config/yabai/scripts/smart_zoom.py"])
        onToast("Zoom окна")
    }

    func toggleFloat(onToast: @escaping (String) -> Void) {
        spawnNonBlocking("\(home)/.config/yabai/scripts/smart_toggle_float.sh", [])
        onToast("Float / Tile")
    }

    func smartBalance(onToast: @escaping (String) -> Void) {
        spawnNonBlocking("/usr/bin/env", ["python3", "\(home)/.config/yabai/scripts/smart_balance.py"])
        onToast("Баланс окон")
    }

    func minimizeWindow(onToast: @escaping (String) -> Void) {
        spawnNonBlocking("/usr/bin/env", ["python3", "\(home)/.config/yabai/scripts/toggle_minimize.py"])
        onToast("Окно скрыто")
    }

    func restoreMinimizedWindow(onToast: @escaping (String) -> Void) {
        spawnNonBlocking("/usr/bin/env", ["python3", "\(home)/.config/yabai/scripts/toggle_minimize.py", "--restore"])
        onToast("Окно восстановлено")
    }

    func closeWindowOrTab(input: InputSynthesizer, onToast: @escaping (String) -> Void) {
        if input.permissionStatus().canSynthesizeInput {
            input.sendKey(.w, flags: .maskCommand)
            onToast("Закрыто (Cmd+W)")
        } else {
            actionQueue.async { [weak self] in
                self?.sendYabai("window", "--close")
                onToast("Окно закрыто")
            }
        }
    }

    func quitFrontmostApp(onSuccess: @escaping (String) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let bundle = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? "Приложение"
        let protectedBundles = [
            "com.apple.finder",
            "com.apple.loginwindow",
            "com.mellvazoa.dualsense-ctrl",
        ]
        if protectedBundles.contains(bundle) {
            onSuccess("\(name) защищено")
            return
        }
        if app.terminate() {
            onSuccess("Закрыто: \(name)")
        } else {
            onSuccess("Не удалось закрыть \(name)")
        }
    }

    func adjustVolume(up: Bool) {
        let bin = resolveExecutable(["\(home)/.local/bin/audio_vol", "\(dotfilesDir)/audio_vol/bin/audio_vol"])
        guard let bin else { return }
        spawnNonBlocking(bin, [up ? "up" : "down", "--osd"])
    }

    func toggleMute() {
        let bin = resolveExecutable(["\(home)/.local/bin/audio_vol", "\(dotfilesDir)/audio_vol/bin/audio_vol"])
        guard let bin else { return }
        spawnNonBlocking(bin, ["mute", "--osd"])
    }

    func togglePlayPause(onToast: @escaping (String) -> Void) {
        guard let bin = resolveExecutable(["/opt/homebrew/bin/nowplaying-cli", "/usr/local/bin/nowplaying-cli"]) else {
            onToast("nowplaying-cli не найден")
            return
        }
        spawnNonBlocking(bin, ["togglePlayPause"])
        onToast("Медиа: Play / Pause")
    }

    func toggleWallpaperGallery() {
        let bin = resolveExecutable(["\(dotfilesDir)/wallpaper_gallery/bin/wallpaper_gallery"])
        guard let bin else { return }
        spawnNonBlocking(bin, ["--toggle"])
    }

    func togglePowerMenu() {
        let bin = resolveExecutable(["\(home)/.local/bin/powermenu", "\(dotfilesDir)/powermenu/bin/powermenu"])
        guard let bin else { return }
        spawnNonBlocking(bin, ["--toggle"])
    }

    func runOcr() {
        let bin = resolveExecutable(["\(home)/.local/bin/ocr_osd", "\(dotfilesDir)/ocr_osd/bin/ocr_osd"])
        guard let bin else { return }
        spawnNonBlocking(bin, [])
    }

    private func resolveExecutable(_ candidates: [String]) -> String? {
        let executable = candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        if executable == nil {
            logFailure("No executable found: \(candidates.joined(separator: ", "))")
        }
        return executable
    }

    private func spawnNonBlocking(_ exe: String, _ args: [String]) {
        actionQueue.async { [weak self] in
            guard let self else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: exe)
            proc.arguments = args
            proc.environment = self.childEnvironment
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.standardError
            let command = ([exe] + args).joined(separator: " ")
            self.observeExit(proc, command: command)
            self.diagnostics.record("spawn: \(command)")
            do {
                try proc.run()
            } catch {
                self.logFailure("\(command): spawn failed: \(error)")
            }
        }
    }

    private func isProcessRunning(exactName: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-x", exactName]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            logFailure("pgrep \(exactName): spawn failed: \(error)")
            return false
        }
    }

    private func killChooseProcesses() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        proc.arguments = ["-x", "choose"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.standardError
        diagnostics.record("toggleLauncher: closing choose")
        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus > 1 {
                logFailure("pkill choose: exited \(proc.terminationStatus)")
            }
        } catch {
            logFailure("pkill choose: spawn failed: \(error)")
        }
        processLock.lock()
        launcherProcess = nil
        processLock.unlock()
        cachedChooseRunning = false
    }

    @discardableResult
    private func sendYabai(_ args: String...) -> String? {
        diagnostics.record("yabai: \(args.joined(separator: " "))")
        let sockPath = "/tmp/yabai_\(userName).socket"
        if let socketOut = queryYabaiSocket(sockPath: sockPath, args: args) {
            return socketOut
        }
        guard let bin = resolveExecutable(["/opt/homebrew/bin/yabai", "/usr/local/bin/yabai"]) else {
            return nil
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["-m"] + args
        proc.environment = childEnvironment
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.standardError
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                logFailure("yabai \(args.joined(separator: " ")): exited \(proc.terminationStatus)")
                return nil
            }
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            logFailure("yabai: spawn failed: \(error)")
            return nil
        }
    }

    private func queryYabaiSocket(sockPath: String, args: [String]) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 350_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(sockPath.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawPtr in
            for (i, byte) in pathBytes.enumerated() {
                rawPtr[i] = UInt8(bitPattern: byte)
            }
        }

        let addrLen = socklen_t(MemoryLayout<sa_family_t>.size + pathBytes.count)
        let connResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, addrLen)
            }
        }
        guard connResult == 0 else { return nil }

        var payload = Data()
        for arg in args {
            payload.append(contentsOf: arg.utf8)
            payload.append(0)
        }
        payload.append(0)

        var lenLE = UInt32(payload.count).littleEndian
        var packet = Data(bytes: &lenLE, count: MemoryLayout<UInt32>.size)
        packet.append(payload)

        let sent = packet.withUnsafeBytes { rawBuf -> Int in
            guard let base = rawBuf.baseAddress else { return -1 }
            return Darwin.send(fd, base, packet.count, 0)
        }
        guard sent == packet.count else { return nil }
        Darwin.shutdown(fd, SHUT_WR)

        var response = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = recv(fd, &buf, buf.count, 0)
            if n < 0 { return nil } // Timeout/error must fall back to the CLI, not report success.
            if n == 0 { break }
            response.append(buf, count: n)
        }
        if response.first == 0x07 {
            let message = String(data: response.dropFirst(), encoding: .utf8) ?? "unknown error"
            logFailure("yabai socket: \(message.trimmingCharacters(in: .whitespacesAndNewlines))")
            return nil
        }
        return String(data: response, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
