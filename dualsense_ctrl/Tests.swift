import CoreGraphics
import Foundation

private var failures: [String] = []

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
        fputs("FAIL: \(message)\n", stderr)
    }
}

private func expectNear(_ actual: Double, _ expected: Double, tol: Double = 1e-6, _ message: String) {
    if abs(actual - expected) > tol {
        failures.append("\(message) (got \(actual), expected \(expected))")
        fputs("FAIL: \(message) (got \(actual), expected \(expected))\n", stderr)
    }
}

private func testControllerConfigDefaultsAndRoundtrip() {
    let cfg = ControllerConfig()
    expect(cfg.cursorDeadzone == 0.11, "default cursorDeadzone")
    expect(cfg.fineSpeedMultiplier == 0.35, "default fineSpeedMultiplier")
    expect(cfg.adaptiveTriggers == true, "default adaptiveTriggers")

    var custom = cfg
    custom.cursorMaxSpeed = 1600
    custom.invertScrollY = true
    custom.adaptiveTriggers = false

    guard let data = try? JSONEncoder().encode(custom),
          let decoded = try? JSONDecoder().decode(ControllerConfig.self, from: data) else {
        failures.append("ControllerConfig JSON roundtrip failed")
        return
    }
    expect(decoded.cursorMaxSpeed == 1600, "decoded cursorMaxSpeed")
    expect(decoded.invertScrollY == true, "decoded invertScrollY")
    expect(decoded.adaptiveTriggers == false, "decoded adaptiveTriggers")
    expect(decoded.scrollDeadzone == 0.13, "decoded untouched scrollDeadzone")
}

private func testThemePaletteHexParsingAndFallback() {
    let fallback = ThemePalette.fromJSON(nil)
    expect(fallback.bgHex == "242641", "fallback bgHex")
    expect(fallback.accentHex == "a0a5e3", "fallback accentHex")

    let json = "{\"bg\":\"101218\",\"accent\":\"ff79c6\",\"accent_light\":\"f8f8f2\"}".data(using: .utf8)
    let parsed = ThemePalette.fromJSON(json)
    expect(parsed.bgHex == "101218", "parsed bgHex")
    expect(parsed.accentHex == "ff79c6", "parsed accentHex")
    let (r, g, b) = parsed.accent.rgbComponents
    expectNear(Double(r), 1.0, tol: 0.01, "parsed red component")
    expectNear(Double(g), Double(0x79) / 255.0, tol: 0.01, "parsed green component")
    expectNear(Double(b), Double(0xC6) / 255.0, tol: 0.01, "parsed blue component")
}

private func testDeadzoneAndResponseCurve() {
    expectNear(InputSynthesizer.responseSpeed(magnitude: 0.0, deadzone: 0.11, exponent: 1.9, maxSpeed: 1000), 0.0, "zero input -> zero")
    expectNear(InputSynthesizer.responseSpeed(magnitude: 0.11, deadzone: 0.11, exponent: 1.9, maxSpeed: 1000), 0.0, "at deadzone -> zero")
    expectNear(InputSynthesizer.responseSpeed(magnitude: 1.0, deadzone: 0.11, exponent: 1.9, maxSpeed: 1000), 1000.0, "full tilt -> maxSpeed")
    expectNear(InputSynthesizer.responseSpeed(magnitude: 1.0, deadzone: 0.11, exponent: 1.9, maxSpeed: 1000, speedMultiplier: 0.35), 350.0, "L2 fine multiplier")

    let mid = InputSynthesizer.responseSpeed(magnitude: 0.555, deadzone: 0.11, exponent: 2.0, maxSpeed: 1000)
    expectNear(mid, 250.0, tol: 0.01, "midpoint quadratic curve")
}

private func testMultiDisplayClamp() {
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let external = CGRect(x: -1920, y: -180, width: 1920, height: 1080)
    let displays = [primary, external]

    // Crossing cleanly into negative Quartz coordinates of external monitor is allowed
    let crossLeft = InputSynthesizer.clampToDisplayBounds(
        candidate: CGPoint(x: -50, y: 300),
        fallbackOrigin: CGPoint(x: 2, y: 300),
        bounds: displays
    )
    expect(crossLeft == CGPoint(x: -50, y: 300), "cross monitor into negative X")

    // Leaving the far top-right edge of primary monitor clamps to maxX - 1 / minY
    let clampTopRight = InputSynthesizer.clampToDisplayBounds(
        candidate: CGPoint(x: 1500, y: -25),
        fallbackOrigin: CGPoint(x: 1430, y: 10),
        bounds: displays
    )
    expect(clampTopRight == CGPoint(x: 1439, y: 0), "clamp primary top-right")
}

private func testInputPermissionCombinations() {
    let cases = [(false, false, false), (true, false, false), (false, true, false), (true, true, true)]
    for (accessibility, postAccess, allowed) in cases {
        let status = InputPermissionStatus(accessibilityTrusted: accessibility, postEventAccess: postAccess)
        expect(status.canSynthesizeInput == allowed,
               "input requires both grants (AX=\(accessibility), post=\(postAccess))")
    }
}

@main
struct DualSenseCtrlTestRunner {
    static func main() {
        testControllerConfigDefaultsAndRoundtrip()
        testThemePaletteHexParsingAndFallback()
        testDeadzoneAndResponseCurve()
        testMultiDisplayClamp()
        testInputPermissionCombinations()

        if !failures.isEmpty {
            fputs("Tests failed (\(failures.count))\n", stderr)
            exit(1)
        }
        print("All 5 DualSenseCtrl unit test suites passed.")
    }
}
