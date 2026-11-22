import AppKit
import AudioToolbox
import Carbon
import CoreAudio
import Darwin
import Foundation
import IOKit.ps

// MARK: - Safe Synchronized Command Runner

enum CmdRunner {
    static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 3.0) -> (status: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let lock = NSLock()
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        do {
            try p.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            return (-1, "", error.localizedDescription)
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = outPipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock(); outData = chunk; lock.unlock()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let chunk = errPipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock(); errData = chunk; lock.unlock()
            group.leave()
        }

        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = sem.wait(timeout: .now() + 0.3)
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            _ = group.wait(timeout: .now() + 0.3)
            return (124, "", "Timed out")
        }

        _ = group.wait(timeout: .now() + 1.0)
        lock.lock()
        let outCopy = outData
        let errCopy = errData
        lock.unlock()
        return (
            p.terminationStatus,
            String(data: outCopy, encoding: .utf8) ?? "",
            String(data: errCopy, encoding: .utf8) ?? ""
        )
    }

    static func spawnDetached(_ exe: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

// MARK: - CPU / SoC Telemetry Service

struct CoreTelemetry {
    let label: String
    let usagePct: Double
    let freqMhz: Int?
}

struct TopProc {
    let name: String
    let valueText: String
}

struct CPUSnapshot {
    let totalPct: Double
    let cpuTemp: Int?
    let gpuTemp: Int?
    let sysPowerW: Double?
    let loadAvg: String
    let cores: [CoreTelemetry]
    let topProcs: [TopProc]
}

enum SystemMonitorService {
    static func fetchCPUSnapshot() -> CPUSnapshot {
        var totalPct = 0.0
        var cpuTemp: Int? = nil
        var gpuTemp: Int? = nil
        var sysPowerW: Double? = nil
        var cores: [CoreTelemetry] = []

        if let data = try? Data(contentsOf: URL(fileURLWithPath: "/tmp/arona_macmon.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let ratio = json["cpu_active_ratio"] as? Double {
                totalPct = min(100.0, max(0.0, ratio * 100.0))
            }
            if let temps = json["temp"] as? [String: Any] {
                if let ct = temps["cpu_temp_avg"] as? Double, ct > 0 { cpuTemp = Int(ct.rounded()) }
                if let gt = temps["gpu_temp_avg"] as? Double, gt > 0 { gpuTemp = Int(gt.rounded()) }
            }
            if let pwr = json["sys_power"] as? Double {
                sysPowerW = pwr
            }
            if let eCores = json["ecpu_cores"] as? [[String: Any]] {
                for (i, c) in eCores.enumerated() {
                    let pct = ((c["active_ratio"] as? Double) ?? 0) * 100.0
                    let mhz = c["freq_mhz"] as? Int
                    cores.append(CoreTelemetry(label: "E\(i)", usagePct: pct, freqMhz: mhz))
                }
            }
            if let pCores = json["pcpu_cores"] as? [[String: Any]] {
                for (i, c) in pCores.enumerated() {
                    let pct = ((c["active_ratio"] as? Double) ?? 0) * 100.0
                    let mhz = c["freq_mhz"] as? Int
                    cores.append(CoreTelemetry(label: "P\(i)", usagePct: pct, freqMhz: mhz))
                }
            }
        }

        if cores.isEmpty {
            let machCores = sampleMachCoreUsage()
            if !machCores.isEmpty {
                totalPct = machCores.reduce(0, +) / Double(machCores.count)
                for (i, v) in machCores.enumerated() {
                    let lbl = i < 4 ? "E\(i)" : "P\(i - 4)"
                    cores.append(CoreTelemetry(label: lbl, usagePct: v, freqMhz: nil))
                }
            }
        }

        var loads = [Double](repeating: 0, count: 3)
        let got = getloadavg(&loads, 3)
        let loadStr = got >= 3 ? String(format: "%.2f %.2f", loads[0], loads[1]) : "--"

        let procs = topCPUProcesses(limit: 5)
        return CPUSnapshot(
            totalPct: totalPct,
            cpuTemp: cpuTemp,
            gpuTemp: gpuTemp,
            sysPowerW: sysPowerW,
            loadAvg: loadStr,
            cores: cores,
            topProcs: procs
        )
    }

    private static func readRawCpuTicks() -> [[UInt32]] {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCpuInfo)
        guard kr == KERN_SUCCESS, let info = cpuInfo else { return [] }
        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        var res: [[UInt32]] = []
        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            res.append([
                UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            ])
        }
        return res
    }

    private static func sampleMachCoreUsage() -> [Double] {
        let a = readRawCpuTicks()
        guard !a.isEmpty else { return [] }
        Thread.sleep(forTimeInterval: 0.12)
        let b = readRawCpuTicks()
        guard b.count == a.count else { return [] }
        return zip(a, b).map { t0, t1 in
            let user = Double(t1[0] &- t0[0])
            let sys = Double(t1[1] &- t0[1])
            let idle = Double(t1[2] &- t0[2])
            let nice = Double(t1[3] &- t0[3])
            let total = user + sys + idle + nice
            guard total > 0 else { return 0 }
            return min(100.0, max(0.0, ((user + sys + nice) / total) * 100.0))
        }
    }

    // MARK: - RAM Snapshot (Mach host_statistics64 + sysctl swap)

    struct RAMSnapshot {
        let totalGB: Double
        let usedGB: Double
        let activeGB: Double
        let wiredGB: Double
        let compressedGB: Double
        let freeGB: Double
        let swapUsedGB: Double
        let swapTotalGB: Double
        let pressurePct: Int
        let topProcs: [TopProc]
    }

    static func fetchRAMSnapshot() -> RAMSnapshot {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let pg = Double(pageSize)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        let gb = 1024.0 * 1024.0 * 1024.0
        var active = 0.0, wired = 0.0, compressed = 0.0
        if kr == KERN_SUCCESS {
            active = (Double(stats.active_count) * pg) / gb
            wired = (Double(stats.wire_count) * pg) / gb
            compressed = (Double(stats.compressor_page_count) * pg) / gb
        }
        let used = max(0, active + wired + compressed)
        let total = totalBytes / gb
        let pct = total > 0 ? min(100, Int(((used / total) * 100.0).rounded())) : 0

        var swapUsed = 0.0
        var swapTotal = 0.0
        var xsw = xsw_usage()
        var swSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &xsw, &swSize, nil, 0) == 0 {
            swapUsed = Double(xsw.xsu_used) / gb
            swapTotal = Double(xsw.xsu_total) / gb
        }

        let procs = topMemoryProcesses(limit: 5)
        return RAMSnapshot(
            totalGB: total,
            usedGB: used,
            activeGB: active,
            wiredGB: wired,
            compressedGB: compressed,
            freeGB: max(0, total - used),
            swapUsedGB: swapUsed,
            swapTotalGB: swapTotal,
            pressurePct: pct,
            topProcs: procs
        )
    }

    private static func topCPUProcesses(limit: Int) -> [TopProc] {
        let res = CmdRunner.run("/bin/ps", ["-Ar", "-o", "%cpu=,comm="], timeout: 1.5)
        guard res.status == 0 else { return [] }
        var out: [TopProc] = []
        for line in res.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let firstSpace = trimmed.firstIndex(where: { $0.isWhitespace }) else { continue }
            let valPart = String(trimmed[..<firstSpace]).trimmingCharacters(in: .whitespaces)
            let cmdPart = String(trimmed[firstSpace...]).trimmingCharacters(in: .whitespaces)
            let baseName = URL(fileURLWithPath: cmdPart).lastPathComponent
            if baseName.isEmpty || baseName == "ps" { continue }
            out.append(TopProc(name: baseName, valueText: "\(valPart)%"))
            if out.count >= limit { break }
        }
        return out
    }

    private static func topMemoryProcesses(limit: Int) -> [TopProc] {
        let res = CmdRunner.run("/bin/ps", ["-Am", "-o", "rss=,comm="], timeout: 1.5)
        guard res.status == 0 else { return [] }
        var out: [TopProc] = []
        for line in res.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let firstSpace = trimmed.firstIndex(where: { $0.isWhitespace }) else { continue }
            let kbStr = String(trimmed[..<firstSpace]).trimmingCharacters(in: .whitespaces)
            let cmdPart = String(trimmed[firstSpace...]).trimmingCharacters(in: .whitespaces)
            guard let kb = Double(kbStr) else { continue }
            let mb = kb / 1024.0
            let name = URL(fileURLWithPath: cmdPart).lastPathComponent
            if name.isEmpty || name == "ps" { continue }
            let txt = mb >= 1024 ? String(format: "%.2f GB", mb / 1024.0) : String(format: "%.0f MB", mb)
            out.append(TopProc(name: name, valueText: txt))
            if out.count >= limit { break }
        }
        return out
    }
}

// MARK: - Battery Service

struct BatterySnapshot {
    let chargePct: Int
    let isCharging: Bool
    let isAC: Bool
    let timeRemaining: String
    let cycles: Int
    let healthPct: Int
    let tempC: Double
    let watts: Double
    let lowPowerMode: Bool
}

enum BatteryService {
    static func fetch() -> BatterySnapshot {
        var pct = 100
        var charging = false
        var isAC = false
        var timeStr = "--"

        let pm = CmdRunner.run("/usr/bin/pmset", ["-g", "batt"], timeout: 1.5)
        if pm.status == 0 {
            let out = pm.stdout
            isAC = out.contains("AC Power")
            charging = out.contains("; charging;") || out.contains("; finishing charge;")
            if let range = out.range(of: #"\d+%"#, options: .regularExpression) {
                pct = Int(out[range].dropLast()) ?? pct
            }
            if let tRange = out.range(of: #"\d+:\d+"#, options: .regularExpression) {
                timeStr = "\(out[tRange])h"
            } else if out.contains("charged") {
                timeStr = "Full"
            } else if charging {
                timeStr = "Calculating"
            }
        }

        var cycles = 0
        var design = 0
        var rawMax = 0
        var tempC = 0.0
        var watts = 0.0

        let io = CmdRunner.run("/usr/sbin/ioreg", ["-rn", "AppleSmartBattery"], timeout: 1.5)
        if io.status == 0 {
            cycles = parseIntProp(io.stdout, key: "CycleCount") ?? 0
            design = parseIntProp(io.stdout, key: "DesignCapacity") ?? 0
            rawMax = parseIntProp(io.stdout, key: "AppleRawMaxCapacity") ?? parseIntProp(io.stdout, key: "NominalChargeCapacity") ?? 0
            if let rawTemp = parseIntProp(io.stdout, key: "Temperature") {
                tempC = Double(rawTemp) / 100.0
            }
            let mv = Double(parseIntProp(io.stdout, key: "Voltage") ?? 0)
            let maRaw = parseInt64Prop(io.stdout, key: "Amperage") ?? 0
            let maSigned = Double(Int64(bitPattern: UInt64(bitPattern: maRaw)))
            watts = abs((mv * maSigned) / 1_000_000.0)
        }

        let health = (design > 0 && rawMax > 0) ? min(100, Int((Double(rawMax) / Double(design) * 100.0).rounded())) : 100
        let lp = ProcessInfo.processInfo.isLowPowerModeEnabled
        return BatterySnapshot(
            chargePct: pct,
            isCharging: charging,
            isAC: isAC,
            timeRemaining: timeStr,
            cycles: cycles,
            healthPct: health,
            tempC: tempC,
            watts: watts,
            lowPowerMode: lp
        )
    }

    private static func parseIntProp(_ text: String, key: String) -> Int? {
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\"\(key)\" = ") {
                let valStr = trimmed.replacingOccurrences(of: "\"\(key)\" = ", with: "")
                return Int(valStr)
            }
        }
        return nil
    }

    private static func parseInt64Prop(_ text: String, key: String) -> Int64? {
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\"\(key)\" = ") {
                let valStr = trimmed.replacingOccurrences(of: "\"\(key)\" = ", with: "")
                if let u = UInt64(valStr) {
                    return Int64(bitPattern: u)
                }
                return Int64(valStr)
            }
        }
        return nil
    }
}

// MARK: - Weather Service (Disk-Cached Instant + Live wttr.in)

struct WeatherDayForecast: Codable {
    let date: String
    let minC: String
    let maxC: String
    let avgC: String
}

struct WeatherSnapshot: Codable {
    let city: String
    let desc: String
    let code: String
    let tempC: String
    let feelsC: String
    let humidity: String
    let windKmph: String
    let pressureMb: String
    let uvIndex: String
    let updatedAt: TimeInterval
    let forecast: [WeatherDayForecast]
}

enum WeatherService {
    static let cacheURL = URL(fileURLWithPath: NSHomeDirectory() + "/.cache/waybar/weather_cache.json")

    static func loadCached() -> WeatherSnapshot? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(WeatherSnapshot.self, from: data)
    }

    static func fetchLiveAsync(completion: @escaping (WeatherSnapshot?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let res = CmdRunner.run("/usr/bin/curl", ["-sf", "--max-time", "4.0", "https://wttr.in/?format=j1&lang=ru"], timeout: 5.0)
            guard res.status == 0,
                  let data = res.stdout.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let curArr = root["current_condition"] as? [[String: Any]],
                  let cur = curArr.first else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let areas = root["nearest_area"] as? [[String: Any]]
            let areaNames = areas?.first?["areaName"] as? [[String: Any]]
            let city = (areaNames?.first?["value"] as? String) ?? "Local"

            let langRu = (cur["lang_ru"] as? [[String: Any]])?.first?["value"] as? String
            let fallbackDesc = (cur["weatherDesc"] as? [[String: Any]])?.first?["value"] as? String
            let desc = langRu ?? fallbackDesc ?? "--"
            let code = (cur["weatherCode"] as? String) ?? "116"
            let tempC = (cur["temp_C"] as? String) ?? "--"
            let feelsC = (cur["FeelsLikeC"] as? String) ?? "--"
            let hum = (cur["humidity"] as? String) ?? "--"
            let wind = (cur["windspeedKmph"] as? String) ?? "--"
            let press = (cur["pressure"] as? String) ?? "--"
            let uv = (cur["uvIndex"] as? String) ?? "--"

            var days: [WeatherDayForecast] = []
            if let rawDays = root["weather"] as? [[String: Any]] {
                for d in rawDays.prefix(3) {
                    days.append(WeatherDayForecast(
                        date: (d["date"] as? String) ?? "",
                        minC: (d["mintempC"] as? String) ?? "--",
                        maxC: (d["maxtempC"] as? String) ?? "--",
                        avgC: (d["avgtempC"] as? String) ?? "--"
                    ))
                }
            }

            let snap = WeatherSnapshot(
                city: city,
                desc: desc,
                code: code,
                tempC: tempC,
                feelsC: feelsC,
                humidity: hum,
                windKmph: wind,
                pressureMb: press,
                uvIndex: uv,
                updatedAt: Date().timeIntervalSince1970,
                forecast: days
            )

            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let encoded = try? JSONEncoder().encode(snap) {
                try? encoded.write(to: cacheURL, options: .atomic)
            }
            DispatchQueue.main.async { completion(snap) }
        }
    }

    static func symbol(for code: String) -> String {
        switch code {
        case "113": return "sun.max.fill"
        case "116": return "cloud.sun.fill"
        case "119", "122": return "cloud.fill"
        case "143", "248", "260": return "cloud.fog.fill"
        case "200", "386", "389", "392", "395": return "cloud.bolt.rain.fill"
        case "227", "230", "320", "323", "326", "329", "332", "335", "338", "368", "371": return "snowflake"
        default: return "cloud.rain.fill"
        }
    }
}

// MARK: - Audio Volume & Device Service (Delegates cleanly to ~/.local/bin/audio_vol)

struct AudioOutputDevice {
    let uid: String
    let name: String
    let isCurrent: Bool
}

enum AudioService {
    private static let bin = NSHomeDirectory() + "/.local/bin/audio_vol"
    private static let serialQueue = DispatchQueue(label: "com.arona.audio.queue")
    private static let volLock = NSLock()
    private static var pendingVol: Int?
    private static var workerScheduled = false

    static func readState() -> (volume: Int, muted: Bool, deviceName: String) {
        let res = CmdRunner.run(bin, ["state"], timeout: 1.5)
        let parts = res.stdout.trimmingCharacters(in: .newlines).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { return (0, false, "Output") }
        return (Int(parts[0]) ?? 0, parts[1] == "1", parts[2])
    }

    static func listDevices() -> [AudioOutputDevice] {
        let res = CmdRunner.run(bin, ["devices"], timeout: 1.5)
        var out: [AudioOutputDevice] = []
        for line in res.stdout.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 3 else { continue }
            if cols[1].localizedCaseInsensitiveContains("BlackHole") { continue }
            out.append(AudioOutputDevice(uid: cols[0], name: cols[1], isCurrent: cols[2] == "1"))
        }
        return out
    }

    static func setVolume(_ pct: Int) {
        let v = max(0, min(100, pct))
        volLock.lock()
        pendingVol = v
        let needSchedule = !workerScheduled
        workerScheduled = true
        volLock.unlock()

        guard needSchedule else { return }
        serialQueue.async {
            while true {
                volLock.lock()
                let next = pendingVol
                pendingVol = nil
                if next == nil {
                    workerScheduled = false
                    volLock.unlock()
                    return
                }
                volLock.unlock()
                if let val = next {
                    _ = CmdRunner.run(bin, ["set", "\(val)"], timeout: 1.5)
                }
            }
        }
    }

    static func toggleMute(completion: @escaping () -> Void) {
        serialQueue.async {
            _ = CmdRunner.run(bin, ["mute"], timeout: 1.5)
            DispatchQueue.main.async { completion() }
        }
    }

    static func selectDevice(uid: String, completion: @escaping () -> Void) {
        serialQueue.async {
            _ = CmdRunner.run(bin, ["select", uid], timeout: 2.0)
            DispatchQueue.main.async { completion() }
        }
    }
}

// MARK: - Media Service (nowplaying-cli)

struct MediaState {
    let title: String
    let artist: String
    let app: String
    let isPlaying: Bool
}

enum MediaService {
    private static let cli = "/opt/homebrew/bin/nowplaying-cli"

    static func fetch() -> MediaState {
        let res = CmdRunner.run(cli, ["get", "title", "artist", "appName", "playbackRate"], timeout: 1.5)
        let lines = res.stdout.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let title = (lines.count > 0 && lines[0] != "null" && !lines[0].isEmpty) ? lines[0] : "Nothing Playing"
        let artist = (lines.count > 1 && lines[1] != "null" && !lines[1].isEmpty) ? lines[1] : "Start Spotify, Browser or Telegram"
        let app = (lines.count > 2 && lines[2] != "null" && !lines[2].isEmpty) ? lines[2] : "Player"
        let rate = (lines.count > 3 ? Double(lines[3]) : nil) ?? 0
        return MediaState(title: title, artist: artist, app: app, isPlaying: rate > 0.0)
    }

    static func send(_ cmd: String) {
        _ = CmdRunner.run(cli, [cmd], timeout: 1.5)
    }
}

// MARK: - Theme & Opacity Services (Replaces rofi/theme_menu & opacity_menu)

struct ThemePresetItem {
    let id: String
    let name: String
    let accentHex: String
    let appearance: String
    let isActive: Bool
    let isLocked: Bool
}

enum ThemeService {
    private static let script = NSHomeDirectory() + "/.config/theme/theme.py"
    private static var pythonBin: String {
        let candidates = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    }

    static func list() -> (mode: String, locked: Bool, presets: [ThemePresetItem]) {
        let res = CmdRunner.run(pythonBin, [script, "--list", "--json"], timeout: 3.0)
        guard res.status == 0,
              let data = res.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("wallpaper", false, [])
        }
        let state = root["state"] as? [String: Any]
        let mode = (state?["mode"] as? String) ?? "wallpaper"
        let active = (state?["preset"] as? String) ?? ""
        let locked = (state?["locked"] as? Bool) ?? false

        var items: [ThemePresetItem] = []
        if let rawPresets = root["presets"] as? [[String: Any]] {
            for p in rawPresets {
                let id = (p["id"] as? String) ?? ""
                let name = (p["name"] as? String) ?? id
                let acc = (p["accent"] as? String) ?? "#a0a5e3"
                let app = (p["appearance"] as? String) ?? "dark"
                items.append(ThemePresetItem(
                    id: id,
                    name: name,
                    accentHex: acc,
                    appearance: app,
                    isActive: mode == "preset" && active == id,
                    isLocked: locked
                ))
            }
        }
        return (mode, locked, items)
    }

    static func apply(args: [String], completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = CmdRunner.run(pythonBin, [script] + args, timeout: 6.0)
            DispatchQueue.main.async { completion() }
        }
    }
}

enum OpacityService {
    private static let yabai = "/opt/homebrew/bin/yabai"

    static func focusedWindowInfo() -> (id: Int?, app: String, pct: Int) {
        let res = CmdRunner.run(yabai, ["-m", "query", "--windows", "--window"], timeout: 1.5)
        guard res.status == 0,
              let data = res.stdout.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, "Focused Window", 100)
        }
        let wid = dict["id"] as? Int
        let app = (dict["app"] as? String) ?? "Window"
        let op = (dict["opacity"] as? Double) ?? 1.0
        return (wid, app, Int((op * 100.0).rounded()))
    }

    static func setOpacity(_ value: Double, windowId: Int?) -> Bool {
        guard let wid = windowId else { return false }
        let valStr = String(format: "%.2f", value)
        return CmdRunner.run(yabai, ["-m", "window", "\(wid)", "--opacity", valStr], timeout: 1.5).status == 0
    }

    static func setFocusDim() {
        _ = CmdRunner.run(yabai, ["-m", "config", "window_opacity", "on"], timeout: 1.5)
        _ = CmdRunner.run(yabai, ["-m", "config", "active_window_opacity", "1.0"], timeout: 1.5)
        _ = CmdRunner.run(yabai, ["-m", "config", "normal_window_opacity", "0.85"], timeout: 1.5)
    }

    static func resetRules(windowId: Int?) {
        if let wid = windowId {
            _ = CmdRunner.run(yabai, ["-m", "window", "\(wid)", "--opacity", "0.0"], timeout: 1.5)
        }
        _ = CmdRunner.run(yabai, ["-m", "config", "active_window_opacity", "1.0"], timeout: 1.5)
        _ = CmdRunner.run(yabai, ["-m", "config", "normal_window_opacity", "1.0"], timeout: 1.5)
        _ = CmdRunner.run(yabai, ["-m", "rule", "--apply"], timeout: 1.5)
    }
}
