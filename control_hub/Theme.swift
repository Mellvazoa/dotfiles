import AppKit
import Foundation

extension NSColor {
    convenience init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    var luminance: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
    }
}

struct BarTheme {
    let islandBg: NSColor      // #121320 (SketchyBar island base)
    let surfaceBg: NSColor     // #242641 (Elevated pill base)
    let accent: NSColor        // #a0a5e3 (Lavender accent)
    let accentLight: NSColor   // #c9ccec
    let textPrimary: NSColor   // #f2f3f6
    let isDark: Bool

    var textMuted: NSColor {
        textPrimary.withAlphaComponent(isDark ? 0.58 : 0.62)
    }

    var borderSubtle: NSColor {
        accent.withAlphaComponent(0.28)
    }

    var borderActive: NSColor {
        accent.withAlphaComponent(0.75)
    }

    var pillIdle: NSColor {
        isDark
            ? surfaceBg.withAlphaComponent(0.55)
            : textPrimary.withAlphaComponent(0.06)
    }

    var pillHover: NSColor {
        accent.withAlphaComponent(isDark ? 0.14 : 0.16)
    }

    var pillActive: NSColor {
        accent.withAlphaComponent(isDark ? 0.22 : 0.24)
    }

    var green: NSColor { NSColor(hex: "a3e49b") ?? .systemGreen }
    var orange: NSColor { NSColor(hex: "f5a97f") ?? .systemOrange }
    var red: NSColor { NSColor(hex: "fc5d7c") ?? .systemRed }
    var blue: NSColor { NSColor(hex: "9ccdfb") ?? .systemBlue }

    static func load() -> BarTheme {
        var islandHex = "121320"
        var surfaceHex = "242641"
        var accentHex = "a0a5e3"
        var accentLightHex = "c9ccec"
        var textHex = "f2f3f6"

        let rofiPath = NSHomeDirectory() + "/.config/rofi/colors.json"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: rofiPath)),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            if let v = dict["bg"], !v.isEmpty { surfaceHex = v }
            if let v = dict["accent"], !v.isEmpty { accentHex = v }
            if let v = dict["accent_light"], !v.isEmpty { accentLightHex = v }
        }

        let lockPath = NSHomeDirectory() + "/.config/lockscreen/current_theme.json"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: lockPath)),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let v = dict["islandHex"] as? String, !v.isEmpty { islandHex = v }
            if let v = dict["accentHex"] as? String, !v.isEmpty { accentHex = v }
            if let v = dict["textWhiteHex"] as? String, !v.isEmpty { textHex = v }
        }

        let island = NSColor(hex: islandHex) ?? NSColor(srgbRed: 0.07, green: 0.075, blue: 0.125, alpha: 1)
        let surface = NSColor(hex: surfaceHex) ?? NSColor(srgbRed: 0.14, green: 0.15, blue: 0.255, alpha: 1)
        let accent = NSColor(hex: accentHex) ?? NSColor(srgbRed: 0.627, green: 0.647, blue: 0.89, alpha: 1)
        let accentLight = NSColor(hex: accentLightHex) ?? NSColor(srgbRed: 0.788, green: 0.8, blue: 0.925, alpha: 1)
        let text = NSColor(hex: textHex) ?? .white

        return BarTheme(
            islandBg: island,
            surfaceBg: surface,
            accent: accent,
            accentLight: accentLight,
            textPrimary: text,
            isDark: island.luminance < 0.5
        )
    }

    static func monoFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let name: String
        switch weight {
        case .heavy, .bold:
            name = "JetBrainsMonoNLNF-Bold"
        case .semibold:
            name = "JetBrainsMonoNLNF-SemiBold"
        case .medium:
            name = "JetBrainsMonoNLNF-Medium"
        default:
            name = "JetBrainsMonoNLNF-Regular"
        }
        if let f = NSFont(name: name, size: size) { return f }
        let alt = name.replacingOccurrences(of: "JetBrainsMonoNLNF", with: "JetBrainsMonoNF")
        if let f = NSFont(name: alt, size: size) { return f }
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func uiFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        return NSFont.systemFont(ofSize: size, weight: weight)
    }
}
