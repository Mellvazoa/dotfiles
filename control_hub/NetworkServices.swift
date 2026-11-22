import AppKit
import CoreLocation
import CoreWLAN
import Darwin
import Foundation
import IOBluetooth
import SystemConfiguration

// MARK: - Models

struct WiFiNetworkInfo: Codable, Equatable {
    let ssid: String
    let rssi: Int
    let channel: Int
    let security: String
    let isSecured: Bool
    var isCurrent: Bool
    var isVerifiedCurrent: Bool
    let isSaved: Bool
    let inRange: Bool

    var bandLabel: String {
        if channel >= 32 { return "5G" }
        if channel > 0 { return "2.4G" }
        return ""
    }

    var signalLevel: Int {
        if !inRange { return 0 }
        if rssi >= -55 { return 3 }
        if rssi >= -68 { return 2 }
        return 1
    }
}

private struct WiFiCacheFile: Codable {
    let networks: [WiFiNetworkInfo]
    let savedSSIDs: [String]
    let lastConnectedSSID: String?
}

struct NetTelemetry {
    var powerOn: Bool = true
    var currentSSID: String? = nil
    var verifiedSSID: String? = nil
    var channel: Int = 0
    var lanIP: String = "--"
    var vpnActive: Bool = false
    var pingMs: Int? = nil
}

struct BTDeviceInfo: Equatable {
    let name: String
    let address: String
    let minorType: String
    let connected: Bool
    let battery: String?
    let rssi: String?

    var sfSymbolName: String {
        let lower = (minorType + " " + name).lowercased()
        if lower.contains("headset") || lower.contains("headphone") || lower.contains("airpods") || lower.contains("buds") {
            return "headphones"
        }
        if lower.contains("gamepad") || lower.contains("controller") || lower.contains("dualsense") || lower.contains("xbox") {
            return "gamecontroller.fill"
        }
        if lower.contains("phone") || lower.contains("iphone") {
            return "iphone"
        }
        if lower.contains("ipad") || lower.contains("tablet") {
            return "ipad"
        }
        if lower.contains("keyboard") {
            return "keyboard"
        }
        if lower.contains("mouse") || lower.contains("trackpad") {
            return "computermouse.fill"
        }
        if lower.contains("speaker") {
            return "hifispeaker.fill"
        }
        return "dot.radiowaves.left.and.right"
    }
}

enum AirDropMode: String, CaseIterable {
    case off = "Off"
    case contactsOnly = "Contacts Only"
    case everyone = "Everyone"

    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .contactsOnly: return "Contacts"
        case .everyone: return "Everyone"
        }
    }

    var detailLabel: String {
        switch self {
        case .off: return "Receiving Off"
        case .contactsOnly: return "Contacts Only"
        case .everyone: return "Everyone"
        }
    }

    var symbolName: String {
        switch self {
        case .off: return "nosign"
        case .contactsOnly: return "person.2.fill"
        case .everyone: return "globe"
        }
    }
}

enum ConnectOutcome {
    case connected(String)
    case needsPassword(String, hint: String?)
    case failed(String)
}

enum BTActionOutcome {
    case ok(String)
    case permissionDenied(String)
    case timedOut(String)
    case failed(String)
}

// MARK: - Wi-Fi Service

final class WiFiService: NSObject, CLLocationManagerDelegate {
    private let ifaceName = "en0"
    private let cacheURL: URL
    private let lock = NSLock()
    private var cwCache: [String: CWNetwork] = [:]
    private let locManager = CLLocationManager()
    private var lastKnownSSID: String?

    override init() {
        let cacheDir = URL(fileURLWithPath: NSHomeDirectory() + "/.cache/waybar", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.cacheURL = cacheDir.appendingPathComponent("wifi_scan_v2.json")
        super.init()
        locManager.delegate = self
    }

    func requestLocationPermissionIfNeeded() {
        if locManager.authorizationStatus == .notDetermined {
            locManager.requestWhenInUseAuthorization()
        }
    }

    // Pure in-memory/disk/SCDynamicStore snapshot (< 3ms, zero subprocess spawns)
    func loadFastSnapshot() -> (telemetry: NetTelemetry, networks: [WiFiNetworkInfo]) {
        var tel = readFastTelemetry()
        let disk = readDiskCache()
        var cached = disk?.networks ?? []
        let saved = disk?.savedSSIDs ?? []
        if lastKnownSSID == nil, let rem = disk?.lastConnectedSSID {
            lock.lock(); lastKnownSSID = rem; lock.unlock()
        }

        if tel.verifiedSSID == nil && tel.powerOn && tel.lanIP != "--" {
            tel.currentSSID = inferDisplaySSID(channel: tel.channel, candidates: cached, saved: saved)
        } else {
            tel.currentSSID = tel.verifiedSSID
        }

        for i in cached.indices {
            cached[i].isVerifiedCurrent = (tel.verifiedSSID != nil && cached[i].ssid == tel.verifiedSSID)
            cached[i].isCurrent = (tel.currentSSID != nil && cached[i].ssid == tel.currentSSID)
        }

        if let cur = tel.currentSSID, !cached.contains(where: { $0.ssid == cur }) {
            let isVer = (tel.verifiedSSID == cur)
            cached.insert(WiFiNetworkInfo(
                ssid: cur,
                rssi: -50,
                channel: tel.channel,
                security: "WPA2",
                isSecured: true,
                isCurrent: true,
                isVerifiedCurrent: isVer,
                isSaved: saved.contains(cur),
                inRange: true
            ), at: 0)
        }

        return (tel, sortNetworks(cached))
    }

    func readFastTelemetry() -> NetTelemetry {
        var tel = NetTelemetry()
        let cw = CWWiFiClient.shared().interface(withName: ifaceName)
        tel.powerOn = cw?.powerOn() ?? true

        if let s = cw?.ssid(), !s.isEmpty {
            tel.verifiedSSID = s
            tel.currentSSID = s
            lock.lock(); lastKnownSSID = s; lock.unlock()
        }
        if let ch = cw?.wlanChannel()?.channelNumber, ch > 0 {
            tel.channel = ch
        }

        if let store = SCDynamicStoreCreate(nil, "AronaControl" as CFString, nil, nil) {
            if let ap = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(ifaceName)/AirPort" as CFString) as? [String: Any] {
                if let pw = ap["Power Status"] as? Bool { tel.powerOn = pw }
                if let ch = ap["CHANNEL"] as? Int, ch > 0 { tel.channel = ch }
                if tel.verifiedSSID == nil, let str = ap["SSID_STR"] as? String, !str.isEmpty, str != "<redacted>" {
                    tel.verifiedSSID = str
                    tel.currentSSID = str
                }
            }
            if let ipDict = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(ifaceName)/IPv4" as CFString) as? [String: Any],
               let addrs = ipDict["Addresses"] as? [String], let first = addrs.first {
                tel.lanIP = first
            }
        }

        tel.vpnActive = detectActiveVPNInterface()
        return tel
    }

    private func detectActiveVPNInterface() -> Bool {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return false }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if isUp, let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: cur.pointee.ifa_name)
                if name.hasPrefix("ppp") || name.hasPrefix("ipsec") || name.hasPrefix("tun") || name.hasPrefix("feth") {
                    return true
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return false
    }

    func fetchPingAsync(completion: @escaping (Int?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let hosts = ["77.88.8.8", "1.1.1.1", "8.8.8.8"]
            for h in hosts {
                let res = Self.runCommand("/sbin/ping", ["-c", "1", "-W", "800", h], timeout: 1.3)
                if res.status == 0, let ms = Self.parsePingMs(res.stdout) {
                    DispatchQueue.main.async { completion(ms) }
                    return
                }
            }
            DispatchQueue.main.async { completion(nil) }
        }
    }

    private static func parsePingMs(_ output: String) -> Int? {
        for line in output.split(separator: "\n") where line.contains("round-trip") || line.contains("rtt") {
            if let eq = line.split(separator: "=").last {
                let comps = eq.trimmingCharacters(in: .whitespaces).split(separator: "/")
                if comps.count >= 2, let val = Double(comps[1]) {
                    return Int(val.rounded())
                }
            }
        }
        if let range = output.range(of: "time=") {
            let sub = output[range.upperBound...]
            let numStr = sub.prefix { $0.isNumber || $0 == "." }
            if let val = Double(numStr) {
                return Int(val.rounded())
            }
        }
        return nil
    }

    func refreshScanAsync(completion: @escaping (NetTelemetry, [WiFiNetworkInfo]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let saved = self.readPreferredSSIDs()
            let savedSet = Set(saved)
            var found: [WiFiNetworkInfo] = []

            let initialTel = self.readFastTelemetry()
            if initialTel.powerOn, let cw = CWWiFiClient.shared().interface(withName: self.ifaceName) {
                if let nets = try? cw.scanForNetworks(withSSID: nil) {
                    var bestBySSID: [String: CWNetwork] = [:]
                    for net in nets {
                        guard let ssid = net.ssid, !ssid.isEmpty else { continue }
                        if let prev = bestBySSID[ssid], prev.rssiValue >= net.rssiValue { continue }
                        bestBySSID[ssid] = net
                    }

                    if !bestBySSID.isEmpty {
                        self.lock.lock()
                        self.cwCache = bestBySSID
                        self.lock.unlock()

                        for (ssid, net) in bestBySSID {
                            let sec = Self.securityString(net)
                            found.append(WiFiNetworkInfo(
                                ssid: ssid,
                                rssi: net.rssiValue,
                                channel: net.wlanChannel?.channelNumber ?? 0,
                                security: sec,
                                isSecured: sec != "Open",
                                isCurrent: false,
                                isVerifiedCurrent: false,
                                isSaved: savedSet.contains(ssid),
                                inRange: true
                            ))
                        }
                    }
                }
            }

            if found.isEmpty && initialTel.powerOn {
                found = self.runScanWifiHelperFallback(savedSet: savedSet, verifiedSSID: initialTel.verifiedSSID)
            }

            // Re-read telemetry after RF scan so connection changes are reflected cleanly
            var tel = self.readFastTelemetry()
            if tel.verifiedSSID == nil && tel.powerOn && tel.lanIP != "--" {
                tel.currentSSID = self.inferDisplaySSID(channel: tel.channel, candidates: found, saved: saved)
            } else {
                tel.currentSSID = tel.verifiedSSID
            }

            for i in found.indices {
                found[i].isVerifiedCurrent = (tel.verifiedSSID != nil && found[i].ssid == tel.verifiedSSID)
                found[i].isCurrent = (tel.currentSSID != nil && found[i].ssid == tel.currentSSID)
            }

            if let cur = tel.currentSSID, !found.contains(where: { $0.ssid == cur }) {
                found.append(WiFiNetworkInfo(
                    ssid: cur,
                    rssi: -48,
                    channel: tel.channel,
                    security: "WPA2",
                    isSecured: true,
                    isCurrent: true,
                    isVerifiedCurrent: tel.verifiedSSID == cur,
                    isSaved: savedSet.contains(cur),
                    inRange: true
                ))
            }

            let inRangeSet = Set(found.map(\.ssid))
            for ssid in saved where !inRangeSet.contains(ssid) {
                found.append(WiFiNetworkInfo(
                    ssid: ssid,
                    rssi: -100,
                    channel: 0,
                    security: "Saved",
                    isSecured: true,
                    isCurrent: false,
                    isVerifiedCurrent: false,
                    isSaved: true,
                    inRange: false
                ))
            }

            let sorted = self.sortNetworks(found)
            self.lock.lock()
            let remembered = self.lastKnownSSID
            self.lock.unlock()
            self.writeDiskCache(WiFiCacheFile(
                networks: sorted.filter(\.inRange),
                savedSSIDs: saved,
                lastConnectedSSID: tel.verifiedSSID ?? remembered
            ))

            DispatchQueue.main.async {
                completion(tel, sorted)
            }
        }
    }

    private func inferDisplaySSID(channel: Int, candidates: [WiFiNetworkInfo], saved: [String]) -> String? {
        lock.lock()
        let remembered = lastKnownSSID
        lock.unlock()
        if let rem = remembered, candidates.contains(where: { $0.ssid == rem && ($0.channel == channel || channel == 0) }) {
            return rem
        }
        if channel > 0 {
            let chanSaved = candidates.filter { $0.channel == channel && $0.isSaved && $0.inRange }
            if chanSaved.count == 1 { return chanSaved[0].ssid }
            if let bestSaved = chanSaved.sorted(by: { $0.rssi > $1.rssi }).first {
                return bestSaved.ssid
            }
        }
        let savedSet = Set(saved)
        return candidates.filter { $0.inRange && savedSet.contains($0.ssid) }
            .sorted(by: { $0.rssi > $1.rssi })
            .first?.ssid
    }

    private func runScanWifiHelperFallback(savedSet: Set<String>, verifiedSSID: String?) -> [WiFiNetworkInfo] {
        let candidates = [
            NSHomeDirectory() + "/.config/rofi/scan_wifi.swift",
            "/Users/new/Documents/Antigravity/waybar/rofi/scan_wifi.swift"
        ]
        guard let script = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return []
        }
        let res = Self.runCommand("/usr/bin/swift", [script], timeout: 6.0)
        guard res.status == 0 else { return [] }
        var out: [WiFiNetworkInfo] = []
        for rawLine in res.stdout.split(separator: "\n") {
            let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 4 else { continue }
            let ssid = cols[0]
            if ssid.isEmpty { continue }
            let rssi = Int(cols[1]) ?? -75
            let sec = cols[2]
            let isVer = cols[3] == "1" || (verifiedSSID != nil && ssid == verifiedSSID)
            let ch = (cols.count >= 5 ? Int(cols[4]) : nil) ?? 0
            out.append(WiFiNetworkInfo(
                ssid: ssid,
                rssi: rssi,
                channel: ch,
                security: sec,
                isSecured: sec != "Open",
                isCurrent: isVer,
                isVerifiedCurrent: isVer,
                isSaved: savedSet.contains(ssid),
                inRange: true
            ))
        }
        return out
    }

    func setPower(_ on: Bool, completion: @escaping (Bool, String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var ok = false
            var errMsg: String?
            if let cw = CWWiFiClient.shared().interface(withName: self.ifaceName) {
                do {
                    try cw.setPower(on)
                    ok = true
                } catch {
                    errMsg = error.localizedDescription
                }
            }
            if !ok {
                let res = Self.runCommand("/usr/sbin/networksetup", ["-setairportpower", self.ifaceName, on ? "on" : "off"], timeout: 5.0)
                ok = res.status == 0 && !Self.hasNetworksetupError(res.stdout + " " + res.stderr)
                if !ok {
                    errMsg = (res.stdout + " " + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            Self.triggerSketchybar()
            DispatchQueue.main.async {
                completion(ok, errMsg)
            }
        }
    }

    func disconnect(completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            CWWiFiClient.shared().interface(withName: self.ifaceName)?.disassociate()
            self.lock.lock(); self.lastKnownSSID = nil; self.lock.unlock()
            Self.triggerSketchybar()
            DispatchQueue.main.async { completion() }
        }
    }

    func connect(to netInfo: WiFiNetworkInfo, password: String?, completion: @escaping (ConnectOutcome) -> Void) {
        let ssid = netInfo.ssid
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let cw = CWWiFiClient.shared().interface(withName: self.ifaceName) else {
                let fallback = self.connectViaNetworksetup(ssid: ssid, password: password)
                DispatchQueue.main.async { completion(fallback) }
                return
            }

            if !cw.powerOn() {
                try? cw.setPower(true)
            }

            self.lock.lock()
            var targetCW = self.cwCache[ssid]
            self.lock.unlock()
            if targetCW == nil, let ssidData = ssid.data(using: .utf8),
               let fresh = try? cw.scanForNetworks(withSSID: ssidData) {
                targetCW = fresh.sorted(by: { $0.rssiValue > $1.rssiValue }).first
                if let f = targetCW {
                    self.lock.lock(); self.cwCache[ssid] = f; self.lock.unlock()
                }
            }

            var coreError: NSError?
            if let cwNet = targetCW {
                do {
                    try cw.associate(to: cwNet, password: password)
                    self.lock.lock(); self.lastKnownSSID = ssid; self.lock.unlock()
                    Self.triggerSketchybar()
                    DispatchQueue.main.async { completion(.connected("Connected to \(ssid)")) }
                    return
                } catch let err as NSError {
                    coreError = err
                }
            }

            // Fallback to Apple-signed networksetup when password was supplied, network is saved, or network is open
            if password != nil || netInfo.isSaved || !netInfo.isSecured {
                let nsOutcome = self.connectViaNetworksetup(ssid: ssid, password: password)
                switch nsOutcome {
                case .connected:
                    self.lock.lock(); self.lastKnownSSID = ssid; self.lock.unlock()
                    Self.triggerSketchybar()
                    DispatchQueue.main.async { completion(nsOutcome) }
                case .needsPassword(let targetSSID, let hint):
                    DispatchQueue.main.async {
                        completion(.needsPassword(targetSSID, hint: hint ?? Self.humanizeConnectError(coreError)))
                    }
                case .failed(let msg):
                    // Preserve real non-auth failures (e.g. out of range, timeout) instead of masking them
                    DispatchQueue.main.async { completion(.failed(msg)) }
                }
                return
            }

            // Unsaved secured network without password -> prompt inline immediately
            DispatchQueue.main.async { completion(.needsPassword(ssid, hint: nil)) }
        }
    }

    private func connectViaNetworksetup(ssid: String, password: String?) -> ConnectOutcome {
        var args = ["-setairportnetwork", ifaceName, ssid]
        if let pwd = password { args.append(pwd) }
        let res = Self.runCommand("/usr/sbin/networksetup", args, timeout: 15.0)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)

        // macOS `networksetup` frequently exits 0 even on failure and writes reason to stdout
        if res.status != 0 || Self.hasNetworksetupError(combined) || !combined.isEmpty {
            let low = combined.lowercased()
            if low.contains("could not find") {
                return .failed("Network '\(ssid)' is out of range")
            }
            if low.contains("timed out") || low.contains("timeout") {
                return .failed("Connection to '\(ssid)' timed out")
            }
            if low.contains("password") || low.contains("auth") || low.contains("-3900") || low.contains("-3905") || low.contains("failed to join") {
                let hint = password == nil ? nil : "Authentication failed — check password"
                return .needsPassword(ssid, hint: hint)
            }
            if res.status != 0 || Self.hasNetworksetupError(combined) {
                return .failed(combined.isEmpty ? "Connection failed" : combined)
            }
        }

        // Verify post-connect association if CoreWLAN SSID is visible to this process
        for _ in 0..<5 {
            let tel = readFastTelemetry()
            if let verified = tel.verifiedSSID {
                if verified == ssid {
                    return .connected("Connected to \(ssid)")
                }
            } else if tel.powerOn && tel.channel > 0 {
                // `networksetup` returned exit 0 cleanly with zero error text and interface is active
                return .connected("Connected to \(ssid)")
            }
            Thread.sleep(forTimeInterval: 0.2)
        }

        let finalTel = readFastTelemetry()
        if let verified = finalTel.verifiedSSID, verified != ssid {
            return .failed("Did not switch from \(verified) to \(ssid)")
        }
        return finalTel.powerOn ? .connected("Connected to \(ssid)") : .failed("Wi-Fi radio is off")
    }

    private static func hasNetworksetupError(_ text: String) -> Bool {
        let low = text.lowercased()
        let markers = [
            "could not find network",
            "failed to join",
            "error:",
            "not a wi-fi interface",
            "invalid",
            "timed out",
            "authentication"
        ]
        if markers.contains(where: { low.contains($0) }) { return true }
        return low.contains("error") && low.contains("-39")
    }

    private static func humanizeConnectError(_ err: NSError?) -> String? {
        guard let err = err else { return nil }
        switch err.code {
        case -3905, -3906, -3900: return "Incorrect password or Keychain denial"
        case -3903: return "Connection timed out"
        case -3931: return "Authentication rejected"
        default: return err.localizedDescription
        }
    }

    private func readPreferredSSIDs() -> [String] {
        let res = Self.runCommand("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", ifaceName], timeout: 2.0)
        guard res.status == 0 else { return [] }
        var ssids: [String] = []
        for line in res.stdout.components(separatedBy: "\n") {
            let lower = line.lowercased()
            if lower.contains("preferred networks on") { continue }
            let trimmedNewlines = line.trimmingCharacters(in: CharacterSet(charactersIn: "\t\r\n"))
            if !trimmedNewlines.isEmpty {
                ssids.append(trimmedNewlines)
            }
        }
        return ssids
    }

    private func sortNetworks(_ list: [WiFiNetworkInfo]) -> [WiFiNetworkInfo] {
        list.sorted { a, b in
            if a.isCurrent != b.isCurrent { return a.isCurrent }
            if a.inRange != b.inRange { return a.inRange }
            if a.isSaved != b.isSaved { return a.isSaved }
            if a.rssi != b.rssi { return a.rssi > b.rssi }
            return a.ssid.localizedCaseInsensitiveCompare(b.ssid) == .orderedAscending
        }
    }

    private func readDiskCache() -> WiFiCacheFile? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(WiFiCacheFile.self, from: data)
    }

    private func writeDiskCache(_ file: WiFiCacheFile) {
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    private static func securityString(_ net: CWNetwork) -> String {
        if net.supportsSecurity(.wpa3Personal) || net.supportsSecurity(.wpa3Enterprise) || net.supportsSecurity(.wpa3Transition) {
            return "WPA3"
        }
        if net.supportsSecurity(.wpa2Personal) || net.supportsSecurity(.wpa2Enterprise) {
            return "WPA2"
        }
        if net.supportsSecurity(.none) {
            return "Open"
        }
        return "Secured"
    }

    static func triggerSketchybar() {
        let candidates = ["/opt/homebrew/bin/sketchybar", "/usr/local/bin/sketchybar"]
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
        _ = runCommand(bin, ["--trigger", "wifi_change"], timeout: 1.5)
    }

    static func runCommand(_ exe: String, _ args: [String], timeout: TimeInterval) -> (status: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let dataLock = NSLock()
        var outData = Data()
        var errData = Data()
        let readGroup = DispatchGroup()

        do {
            try p.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            return (-1, "", error.localizedDescription)
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = outPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock(); outData = chunk; dataLock.unlock()
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = errPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock(); errData = chunk; dataLock.unlock()
            readGroup.leave()
        }

        let waitSem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in waitSem.signal() }
        if waitSem.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = waitSem.wait(timeout: .now() + 0.3)
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            _ = readGroup.wait(timeout: .now() + 0.3)
            return (124, "", "Command timed out")
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        dataLock.lock()
        let outCopy = outData
        let errCopy = errData
        dataLock.unlock()
        return (
            p.terminationStatus,
            String(data: outCopy, encoding: .utf8) ?? "",
            String(data: errCopy, encoding: .utf8) ?? ""
        )
    }
}

// MARK: - Bluetooth Service

final class BluetoothService {
    private let stateLock = NSLock()
    private var activeOperation = false

    func fetchStateAsync(completion: @escaping (Result<(powerOn: Bool, devices: [BTDeviceInfo]), Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let res = Self.parseSystemProfiler()
            DispatchQueue.main.async {
                completion(res)
            }
        }
    }

    private static func parseSystemProfiler() -> Result<(powerOn: Bool, devices: [BTDeviceInfo]), Error> {
        let res = WiFiService.runCommand("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 3.0)
        guard res.status == 0,
              let data = res.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["SPBluetoothDataType"] as? [[String: Any]],
              let top = arr.first else {
            let msg = res.status == 124 ? "Bluetooth query timed out" : "Failed to query Bluetooth state"
            return .failure(NSError(domain: "AronaControl.BT", code: Int(res.status), userInfo: [NSLocalizedDescriptionKey: msg]))
        }

        let ctrl = top["controller_properties"] as? [String: Any]
        let stateStr = (ctrl?["controller_state"] as? String) ?? ""
        let powerOn = stateStr.contains("on")

        var devices: [BTDeviceInfo] = []
        if let connList = top["device_connected"] as? [[String: Any]] {
            devices.append(contentsOf: extractDevices(connList, connected: true))
        }
        if let discList = top["device_not_connected"] as? [[String: Any]] {
            devices.append(contentsOf: extractDevices(discList, connected: false))
        }
        return .success((powerOn, devices))
    }

    private static func extractDevices(_ items: [[String: Any]], connected: Bool) -> [BTDeviceInfo] {
        var out: [BTDeviceInfo] = []
        for entry in items {
            for (name, rawProps) in entry {
                guard let props = rawProps as? [String: Any] else { continue }
                let addr = (props["device_address"] as? String) ?? ""
                if addr.isEmpty { continue }
                let minor = (props["device_minorType"] as? String) ?? ""
                let rssi = props["device_rssi"] as? String
                let batt = (props["device_batteryLevelMain"] as? String)
                    ?? (props["device_batteryLevelLeft"] as? String)
                    ?? (props["device_batteryLevelCase"] as? String)
                out.append(BTDeviceInfo(
                    name: name,
                    address: addr,
                    minorType: minor,
                    connected: connected,
                    battery: batt,
                    rssi: rssi
                ))
            }
        }
        return out.sorted {
            if $0.connected != $1.connected { return $0.connected }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func togglePower(_ on: Bool, completion: @escaping (BTActionOutcome) -> Void) {
        let target: Int32 = on ? 1 : 0
        runExclusiveWatchdog(timeout: 3.0) {
            guard let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY),
                  let sym = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState") else {
                return .failed("Bluetooth controller API unavailable")
            }
            typealias SetPowerFn = @convention(c) (Int32) -> Void
            let setPower = unsafeBitCast(sym, to: SetPowerFn.self)
            setPower(target)
            Thread.sleep(forTimeInterval: 0.35)
            return .ok(on ? "Bluetooth On" : "Bluetooth Off")
        } completion: { outcome in
            completion(outcome)
        }
    }

    func toggleDeviceConnection(_ device: BTDeviceInfo, completion: @escaping (BTActionOutcome) -> Void) {
        let shouldConnect = !device.connected
        let addr = device.address
        runExclusiveWatchdog(timeout: 4.5) {
            guard let btDev = IOBluetoothDevice(addressString: addr) else {
                return .failed("Device not found: \(device.name)")
            }
            let status: IOReturn = shouldConnect ? btDev.openConnection() : btDev.closeConnection()
            if status == kIOReturnSuccess {
                return .ok(shouldConnect ? "Connected \(device.name)" : "Disconnected \(device.name)")
            }
            if status == kIOReturnNotPermitted {
                return .permissionDenied("Grant Bluetooth permission in System Settings")
            }
            return .failed(shouldConnect ? "Could not connect to \(device.name) (err \(status))" : "Disconnect failed (err \(status))")
        } completion: { outcome in
            completion(outcome)
        }
    }

    private func runExclusiveWatchdog(
        timeout: TimeInterval,
        work: @escaping () -> BTActionOutcome,
        completion: @escaping (BTActionOutcome) -> Void
    ) {
        stateLock.lock()
        if activeOperation {
            stateLock.unlock()
            completion(.failed("Bluetooth operation already in progress"))
            return
        }
        activeOperation = true
        stateLock.unlock()

        let cbLock = NSLock()
        var completed = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = work()
            self?.stateLock.lock()
            self?.activeOperation = false
            self?.stateLock.unlock()

            cbLock.lock()
            let already = completed
            completed = true
            cbLock.unlock()
            if !already {
                DispatchQueue.main.async { completion(outcome) }
            }
        }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
            cbLock.lock()
            let already = completed
            completed = true
            cbLock.unlock()
            if !already {
                // Keep activeOperation guarded briefly if underlying XPC thread is stuck
                DispatchQueue.main.async {
                    completion(.timedOut("Bluetooth did not respond — check Settings ↗"))
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                    self?.stateLock.lock()
                    self?.activeOperation = false
                    self?.stateLock.unlock()
                }
            }
        }
    }

    func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - AirDrop Service

final class AirDropService {
    private let domain = "com.apple.sharingd" as CFString
    private let key = "DiscoverableMode" as CFString
    private let serialQueue = DispatchQueue(label: "com.arona.airdrop.queue")

    func readMode() -> AirDropMode {
        CFPreferencesAppSynchronize(domain)
        if let raw = CFPreferencesCopyAppValue(key, domain) as? String {
            if let mode = AirDropMode(rawValue: raw) {
                return mode
            }
            if raw.lowercased().contains("everyone") { return .everyone }
            if raw.lowercased().contains("contacts") { return .contactsOnly }
        }
        return .off
    }

    func setMode(_ mode: AirDropMode, completion: @escaping (_ mode: AirDropMode, _ error: String?) -> Void) {
        serialQueue.async {
            let writeRes = WiFiService.runCommand("/usr/bin/defaults", ["write", "com.apple.sharingd", "DiscoverableMode", "-string", mode.rawValue], timeout: 2.0)
            guard writeRes.status == 0 else {
                let current = self.readMode()
                DispatchQueue.main.async {
                    completion(current, "Failed to update AirDrop preference")
                }
                return
            }
            _ = WiFiService.runCommand("/usr/bin/killall", ["sharingd"], timeout: 2.0)
            Thread.sleep(forTimeInterval: 0.25)
            let updated = self.readMode()
            let err: String? = (updated == mode) ? nil : "AirDrop mode did not apply"
            DispatchQueue.main.async {
                completion(updated, err)
            }
        }
    }

    func openAirDropWindow() {
        let appURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}
