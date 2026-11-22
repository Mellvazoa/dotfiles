import AppKit
import Foundation

struct ControllerConfig: Codable {
    var cursorMaxSpeed: Double = 1350.0
    var cursorDeadzone: Double = 0.11
    var cursorExponent: Double = 1.9
    var fineSpeedMultiplier: Double = 0.35
    var touchpadSensitivity: Double = 780.0
    var scrollMaxSpeed: Double = 1150.0
    var scrollDeadzone: Double = 0.13
    var invertScrollY: Bool = false
    var adaptiveTriggers: Bool = true
    var hapticsEnabled: Bool = true
    var lightbarEnabled: Bool = true
    var longPressDuration: Double = 0.48
    var quitLongPressDuration: Double = 0.68
    var pauseLongPressDuration: Double = 0.85

    static let configPath = NSHomeDirectory() + "/.config/dualsense_ctrl/config.json"

    static func load() -> ControllerConfig {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let decoded = try? JSONDecoder().decode(ControllerConfig.self, from: data) else {
            return ControllerConfig()
        }
        return decoded
    }

    func saveDefaultIfMissing() {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: Self.configPath)
        guard !fm.fileExists(atPath: Self.configPath) else { return }
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: url)
        }
    }
}

struct ThemePalette: Equatable {
    let bgHex: String
    let accentHex: String
    let accentLightHex: String

    var bg: NSColor { NSColor(hex: bgHex) ?? NSColor(hex: "1e1b2e")! }
    var accent: NSColor { NSColor(hex: accentHex) ?? NSColor(hex: "a0a5e3")! }
    var accentLight: NSColor { NSColor(hex: accentLightHex) ?? NSColor(hex: "c9ccec")! }

    static let colorsPath = NSHomeDirectory() + "/.config/rofi/colors.json"

    static func currentMtime() -> Date? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: colorsPath) else {
            return nil
        }
        return attrs[.modificationDate] as? Date
    }

    static func load() -> ThemePalette {
        fromJSON(try? Data(contentsOf: URL(fileURLWithPath: colorsPath)))
    }

    static func fromJSON(_ data: Data?) -> ThemePalette {
        let fallback = ThemePalette(bgHex: "242641", accentHex: "a0a5e3", accentLightHex: "c9ccec")
        guard let data,
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return fallback
        }
        return ThemePalette(
            bgHex: dict["bg"] ?? fallback.bgHex,
            accentHex: dict["accent"] ?? fallback.accentHex,
            accentLightHex: dict["accent_light"] ?? fallback.accentLightHex
        )
    }
}

extension NSColor {
    convenience init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    var rgbComponents: (r: Float, g: Float, b: Float) {
        let conv = usingColorSpace(.sRGB) ?? self
        return (Float(conv.redComponent), Float(conv.greenComponent), Float(conv.blueComponent))
    }
}
