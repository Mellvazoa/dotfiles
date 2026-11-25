import AppKit
import CoreGraphics
import QuartzCore

// Capture a window independently of the mouse-through overlay above it.
@_silgen_name("CGWindowListCreateImage")
func CGSWindowListCreateImage(
    _ screenBounds: CGRect,
    _ listOption: UInt32,
    _ windowID: UInt32,
    _ imageOption: UInt32
) -> CGImage?

private let kSockPath = "/tmp/yabai_animd_\(getuid()).sock"

struct YabaiFrame: Decodable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }
}

struct YabaiWindow: Decodable {
    let id: UInt32
    let frame: YabaiFrame
    let app: String
    let opacity: Double
    let isVisible: Bool
    enum CodingKeys: String, CodingKey {
        case id, frame, app, opacity
        case isVisible = "is-visible"
    }
}

struct YabaiSpace: Decodable {
    let index: Int
    let display: Int
    let isVisible: Bool
    enum CodingKeys: String, CodingKey {
        case index, display
        case isVisible = "is-visible"
    }
}

struct YabaiDisplay: Decodable {
    let id: Int
    let index: Int
    let frame: YabaiFrame
}

private let kYabaiSockPath: String = {
    let user = ProcessInfo.processInfo.environment["USER"] ?? NSUserName()
    return "/tmp/yabai_\(user).socket"
}()

@discardableResult
private func sendYabaiFast(_ args: [String], timeoutMs: Int = 600) -> Data? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }

    var tv = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = kYabaiSockPath.utf8CString
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
        for i in 0..<min(pathBytes.count, 103) {
            raw[i] = pathBytes[i]
        }
    }

    let connRes = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
            connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connRes == 0 else { return nil }

    // Strip leading "-m" if present since yabai socket protocol takes domain arguments directly
    let cleanArgs = (args.first == "-m") ? Array(args.dropFirst()) : args
    var payload = Data()
    for a in cleanArgs {
        if let d = a.data(using: .utf8) {
            payload.append(d)
        }
        payload.append(0)
    }
    payload.append(0)

    var lenLE = UInt32(payload.count).littleEndian
    var packet = Data(bytes: &lenLE, count: 4)
    packet.append(payload)

    packet.withUnsafeBytes { rawBuf in
        if let base = rawBuf.baseAddress {
            _ = write(fd, base, packet.count)
        }
    }
    shutdown(fd, SHUT_WR)

    var response = Data()
    var buf = [UInt8](repeating: 0, count: 16384)
    while true {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        response.append(buf, count: n)
    }
    return response
}

private func captureWindowCGImage(_ wid: UInt32) -> CGImage? {
    CGSWindowListCreateImage(
        .null,
        CGWindowListOption.optionIncludingWindow.rawValue,
        wid,
        CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue
    )
}

private func query<T: Decodable>(_ args: [String], as: T.Type) -> T? {
    guard let data = sendYabaiFast(["query"] + args) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
}

private struct Surface {
    let id: UInt32
    let frame: CGRect
    let opacity: Float
    let image: CGImage
}

private struct Scene {
    // WindowServer lists windows from front to back.
    let surfaces: [Surface]

    init?(space: Int, region: CGRect, previous: [UInt32: Surface] = [:]) {
        guard let windows = query(["--windows", "--space", String(space)], as: [YabaiWindow].self),
              let order = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
                as? [[String: Any]] else { return nil }
        let ids = Set(windows.filter {
            $0.isVisible && ($0.opacity == 0 || $0.opacity > 0.01) &&
            $0.app != "wallpaper_gallery" && $0.app != "tg_music"
        }.map(\.id))
        let layout = order.compactMap { entry -> (id: UInt32, frame: CGRect, alpha: Float)? in
            guard let id = entry[kCGWindowNumber as String] as? UInt32, ids.contains(id),
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.intersects(region),
                  let alpha = entry[kCGWindowAlpha as String] as? Float, alpha > 0.01 else { return nil }
            return (id, frame, alpha)
        }
        var captured = [Surface?](repeating: nil, count: layout.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: layout.count) { index in
            let (id, frame, alpha) = layout[index]
            let prior = previous[id]
            guard let image = prior?.frame.size == frame.size ? prior?.image : captureWindowCGImage(id) else { return }
            let surface = Surface(id: id, frame: frame, opacity: alpha, image: image)
            lock.lock()
            captured[index] = surface
            lock.unlock()
        }
        surfaces = captured.compactMap { $0 }
        guard surfaces.count == layout.count else { return nil }
    }
}

private func animate(_ layer: CALayer, _ key: String, from: Any, to: Any,
                     duration: Double, timing: CAMediaTimingFunction) {
    let animation = CABasicAnimation(keyPath: key)
    animation.fromValue = from
    animation.toValue = to
    animation.duration = duration
    animation.timingFunction = timing
    layer.add(animation, forKey: key)
}

private final class WindowCompositor {
    private var token: String?
    private var space = 0
    private var region = CGRect.zero
    private var scale: CGFloat = 1
    private var before: Scene?
    private var backdrop: CGImage?
    private var overlay: NSWindow?
    private var cleanup: DispatchWorkItem?
    private let root = CALayer()
    var active: Bool { token != nil }

    func begin(token: String, space requested: Int) -> String {
        guard !active else { return "BUSY" }
        let selector = requested > 0 ? ["--spaces", "--space", String(requested)] : ["--spaces", "--space"]
        guard CGPreflightScreenCaptureAccess() else { return "SKIP screen recording permission" }
        guard let space = query(selector, as: YabaiSpace.self), space.isVisible else { return "SKIP space" }
        guard let display = query(["--displays", "--display", String(space.display)], as: YabaiDisplay.self),
              let screen = NSScreen.screens.first(where: {
                  ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? Int) == display.id
              }) else { return "SKIP display" }
        self.space = space.index
        scale = screen.backingScaleFactor
        let displayFrame = display.frame.cgRect
        region = displayFrame
        // Leave system UI and the user's external bar live above the transition.
        var top = screen.frame.maxY - screen.visibleFrame.maxY
        if let data = sendYabaiFast(["config", "external_bar"]),
           let config = String(data: data, encoding: .utf8) {
            let fields = config.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
            if fields.count == 3, fields[0] == "all" || (fields[0] == "main" && display.id == CGMainDisplayID()) {
                top = max(top, Double(fields[1]) ?? 0)
            }
        }
        region.origin.y += top
        region.size.height -= top
        guard let scene = Scene(space: space.index, region: region), let bottom = scene.surfaces.last else { return "SKIP window captures" }
        guard let background = CGSWindowListCreateImage(region, CGWindowListOption.optionOnScreenBelowWindow.rawValue,
                                                        bottom.id, CGWindowImageOption.bestResolution.rawValue),
              let freeze = CGSWindowListCreateImage(region, CGWindowListOption.optionOnScreenOnly.rawValue, 0,
                                                    CGWindowImageOption.bestResolution.rawValue) else { return "SKIP desktop capture" }
        if ProcessInfo.processInfo.environment["WIN_ANIM_TRACE"] != nil {
            fputs("region \(region) scale \(scale)\n", stderr)
        }
        self.token = token
        before = scene
        backdrop = background
        let frame = CGRect(origin: screen.frame.origin, size: region.size)
        let window = overlay ?? NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        overlay = window
        window.setFrame(frame, display: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.alphaValue = 0.999
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.animationBehavior = .none
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.contentView?.wantsLayer = true
        window.contentView?.layer = root
        root.frame = CGRect(origin: .zero, size: frame.size)
        root.contentsScale = scale
        root.removeAllAnimations()
        root.opacity = 1
        root.contents = freeze
        window.orderFrontRegardless()
        CATransaction.commit()
        CATransaction.flush()
        finishLater(token: token, delay: 1.2)
        return "OK"
    }

    private func bounds(_ frame: CGRect) -> CGRect {
        CGRect(x: 0, y: -frame.height, width: frame.width, height: frame.height)
    }

    private func position(_ frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX - region.minX, y: region.maxY - frame.minY)
    }

    func commit(token: String, milliseconds: Int) -> String {
        guard token == self.token, let before = before else { return "SKIP" }
        let old = Dictionary(uniqueKeysWithValues: before.surfaces.map { ($0.id, $0) })
        guard let after = Scene(space: space, region: region, previous: old), !after.surfaces.isEmpty else {
            finish(token: token)
            return "SKIP"
        }
        let new = Dictionary(uniqueKeysWithValues: after.surfaces.map { ($0.id, $0) })
        let duration = Double(min(350, max(100, milliseconds))) / 1000
        let timing = CAMediaTimingFunction(controlPoints: 0.27, 0.33, 0.24, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.contents = backdrop
        // Departing peers remain behind the window that is zooming to the front.
        let stacking = before.surfaces.reversed().map(\.id).filter { new[$0] == nil }
            + after.surfaces.reversed().map(\.id)
        for id in stacking {
            guard let first = old[id] ?? new[id], let last = new[id] ?? old[id] else { continue }
            if ProcessInfo.processInfo.environment["WIN_ANIM_TRACE"] != nil {
                fputs("id \(id) from \(first.frame) image \(first.image.width)x\(first.image.height) to \(last.frame) image \(last.image.width)x\(last.image.height)\n", stderr)
            }
            let card = CALayer()
            card.anchorPoint = CGPoint(x: 0, y: 1)
            card.masksToBounds = true
            // Keep the content coordinate (0, 0) at the top-left for every intermediate size.
            card.bounds = bounds(last.frame)
            card.position = position(last.frame)
            card.opacity = new[id]?.opacity ?? 0
            root.addSublayer(card)

            func bitmap(_ surface: Surface) -> CALayer {
                let layer = CALayer()
                let density = max(1, (CGFloat(surface.image.width) / surface.frame.width).rounded())
                layer.contents = surface.image
                layer.contentsScale = density
                // The bitmap layer has immutable, pixel-matched bounds. Only its parent clips.
                layer.contentsGravity = .resize
                layer.anchorPoint = CGPoint(x: 0, y: 1)
                layer.bounds.size = CGSize(width: CGFloat(surface.image.width) / density,
                                           height: CGFloat(surface.image.height) / density)
                layer.position = .zero
                card.addSublayer(layer)
                return layer
            }
            if first.frame.size != last.frame.size {
                let destinationLayer: CALayer
                // Both textures keep their original pixel density. The larger surface fills
                // newly exposed pixels while the application changes its line wrapping.
                if last.frame.width * last.frame.height >= first.frame.width * first.frame.height {
                    destinationLayer = bitmap(last)
                    let outgoing = bitmap(first)
                    outgoing.opacity = 0
                    animate(outgoing, "opacity", from: 1, to: 0, duration: duration * 0.48, timing: timing)
                } else {
                    _ = bitmap(first)
                    let incoming = bitmap(last)
                    destinationLayer = incoming
                    animate(incoming, "opacity", from: 0, to: 1, duration: duration, timing: timing)
                }
                refreshContents(last.id, frame: last.frame, card: card, layer: destinationLayer, token: token, until: CACurrentMediaTime() + duration)
                animate(card, "bounds", from: bounds(first.frame), to: card.bounds,
                        duration: duration, timing: timing)
            } else {
                let destination = bitmap(last)
                if new[id] != nil && first.frame.origin != last.frame.origin {
                    refreshContents(id, frame: last.frame, card: card, layer: destination, token: token,
                                    until: CACurrentMediaTime() + duration)
                }
            }
            if first.frame.origin != last.frame.origin {
                animate(card, "position", from: position(first.frame), to: card.position,
                        duration: duration, timing: timing)
            }
            let startOpacity = old[id]?.opacity ?? 0
            if startOpacity != card.opacity {
                animate(card, "opacity", from: startOpacity, to: card.opacity, duration: duration, timing: timing)
            }
        }
        // Fade the last few pixels into the actual desktop, including native shadows and borders.
        let handoff = CAKeyframeAnimation(keyPath: "opacity")
        handoff.values = [1, 1, 0]
        handoff.keyTimes = [0, 0.78, 1]
        handoff.duration = duration
        root.opacity = 0
        root.add(handoff, forKey: "handoff")
        CATransaction.commit()
        CATransaction.flush()
        finishLater(token: token, delay: duration)
        return "OK"
    }

    // Chrome can acknowledge its new bounds before repainting the webpage. Refresh the
    // destination until handoff. Keep at most one capture in flight per resizing window.
    private func refreshContents(_ id: UInt32, frame: CGRect, card: CALayer, layer: CALayer,
                                 token: String, until deadline: Double) {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 1.0 / 60) {
            guard CACurrentMediaTime() < deadline,
                  let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                  let rect = info.first?[kCGWindowBounds as String] as? NSDictionary,
                  let latest = CGRect(dictionaryRepresentation: rect),
                  let image = captureWindowCGImage(id) else { return }
            DispatchQueue.main.async {
                let remaining = deadline - CACurrentMediaTime()
                guard self.token == token, remaining > 0 else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                // yabai's grid can resize first and deliver the move one refresh later.
                // Continue from the currently displayed geometry if WindowServer catches up.
                if latest != frame {
                    let shown = card.presentation() ?? card
                    let fromBounds = shown.bounds
                    let fromPosition = shown.position
                    card.bounds = self.bounds(latest)
                    card.position = self.position(latest)
                    let easing = CAMediaTimingFunction(name: .easeOut)
                    animate(card, "bounds", from: fromBounds, to: card.bounds, duration: remaining, timing: easing)
                    animate(card, "position", from: fromPosition, to: card.position, duration: remaining, timing: easing)
                }
                let density = layer.contentsScale
                layer.bounds.size = CGSize(width: CGFloat(image.width) / density, height: CGFloat(image.height) / density)
                layer.contents = image
                CATransaction.commit()
                self.refreshContents(id, frame: latest, card: card, layer: layer, token: token, until: deadline)
            }
        }
    }

    private func finishLater(token: String, delay: Double) {
        cleanup?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.finish(token: token) }
        cleanup = job
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
    }

    func finish(token: String) {
        guard self.token == token else { return }
        cleanup?.cancel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay?.orderOut(nil)
        root.sublayers = nil
        root.contents = nil
        CATransaction.commit()
        before = nil
        backdrop = nil
        self.token = nil
    }
}

private let compositor = WindowCompositor()
final class SocketServer {
    private var listenFd: Int32 = -1
    private let ioQueue = DispatchQueue(label: "com.arona.win_animd.socket", qos: .userInteractive, attributes: .concurrent)

    func start() {
        unlink(kSockPath)
        listenFd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFd >= 0 else {
            fputs("win_animd: failed to create socket\n", stderr)
            exit(1)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = kSockPath.utf8CString
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
            for i in 0..<min(pathBytes.count, 103) {
                raw[i] = pathBytes[i]
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(listenFd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            fputs("win_animd: bind failed\n", stderr)
            exit(1)
        }

        chmod(kSockPath, 0o600)
        guard listen(listenFd, 16) == 0 else {
            fputs("win_animd: listen failed\n", stderr)
            exit(1)
        }

        ioQueue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    private func acceptLoop() {
        while true {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(listenFd, sa, &clientLen)
                }
            }
            if clientFd < 0 { continue }

            ioQueue.async {
                self.handleClient(clientFd)
            }
        }
    }

    private func handleClient(_ fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count - 1)
        guard n > 0 else {
            close(fd)
            return
        }
        let line = String(bytes: buf[0..<n], encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = line.split(separator: " ").map(String.init)
        let cmd = parts.first?.uppercased() ?? ""

        let reply: String
        switch cmd {
        case "PING":
            reply = "PONG"
        case "STATUS":
            reply = DispatchQueue.main.sync { compositor.active ? "ANIMATING" : "IDLE" }
        case "BEGIN" where parts.count == 3:
            reply = DispatchQueue.main.sync {
                compositor.begin(token: parts[1], space: Int(parts[2]) ?? 0)
            }
        case "COMMIT" where parts.count == 3:
            reply = DispatchQueue.main.sync {
                compositor.commit(token: parts[1], milliseconds: Int(parts[2]) ?? 200)
            }
        case "ABORT" where parts.count == 2:
            DispatchQueue.main.sync { compositor.finish(token: parts[1]) }
            reply = "OK"
        default:
            reply = "ERR"
        }
        _ = (reply + "\n").withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }
}

private func sendSocketCommand(_ command: String, timeoutMs: Int = 500) -> String? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }

    var tv = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = kSockPath.utf8CString
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
        for i in 0..<min(pathBytes.count, 103) {
            raw[i] = pathBytes[i]
        }
    }

    let connRes = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
            connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connRes == 0 else { return nil }

    let msg = command + "\n"
    _ = msg.withCString { ptr in
        write(fd, ptr, strlen(ptr))
    }

    var buf = [UInt8](repeating: 0, count: 512)
    let n = read(fd, &buf, buf.count - 1)
    guard n > 0 else { return nil }
    return String(bytes: buf[0..<n], encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
}

signal(SIGPIPE, SIG_IGN)
let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "--ping":
    exit(sendSocketCommand("PING") == "PONG" ? 0 : 1)
case "--status":
    print(sendSocketCommand("STATUS") ?? "OFFLINE")
case "--toggle-zoom", "--toggle-float", "--yabai":
    let scripts = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts")
    let task = Process()
    switch args[0] {
    case "--toggle-zoom": task.executableURL = scripts.appendingPathComponent("smart_zoom.py")
    case "--toggle-float": task.executableURL = scripts.appendingPathComponent("smart_toggle_float.sh")
    default:
        task.executableURL = scripts.appendingPathComponent("anim_client.py")
        task.arguments = Array(args.dropFirst())
    }
    try task.run()
    task.waitUntilExit()
    exit(task.terminationStatus)
case "--daemon", nil:
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let server = SocketServer()
    server.start()
    app.run()
default: exit(2)
}
