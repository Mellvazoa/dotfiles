import CoreHaptics
import Foundation
import GameController

enum LightbarState: Equatable {
    case active(hex: String)
    case layer2
    case paused
}

enum HapticPatternKind {
    case tap
    case confirm
    case warning
    case modeToggle
}

final class DualSenseFeedback {
    private var controller: GCController?
    private var hapticEngine: CHHapticEngine?
    private var lastLightbarState: LightbarState?
    private var triggersActive: Bool?
    private var lastL2Mode: Bool?

    func attach(to controller: GCController, config: ControllerConfig, palette: ThemePalette, paused: Bool, l2Held: Bool) {
        detach()
        self.controller = controller
        self.lastLightbarState = nil
        self.triggersActive = nil
        self.lastL2Mode = nil

        if config.hapticsEnabled, let haptics = controller.haptics {
            let engine = haptics.createEngine(withLocality: .default)
            engine?.isAutoShutdownEnabled = true
            engine?.resetHandler = { [weak self] in
                try? self?.hapticEngine?.start()
            }
            engine?.stoppedHandler = { _ in }
            self.hapticEngine = engine
        }

        syncVisualState(config: config, palette: palette, paused: paused, l2Held: l2Held)
    }

    func detach() {
        if let ds = controller?.extendedGamepad as? GCDualSenseGamepad {
            ds.leftTrigger.setModeOff()
            ds.rightTrigger.setModeOff()
        }
        hapticEngine?.stop(completionHandler: nil)
        hapticEngine = nil
        controller = nil
        lastLightbarState = nil
        triggersActive = nil
        lastL2Mode = nil
    }

    func syncVisualState(config: ControllerConfig, palette: ThemePalette, paused: Bool, l2Held: Bool) {
        guard let controller else { return }

        if config.lightbarEnabled, let light = controller.light {
            let desired: LightbarState = paused ? .paused : (l2Held ? .layer2 : .active(hex: palette.accentHex))
            if desired != lastLightbarState {
                lastLightbarState = desired
                switch desired {
                case .paused:
                    light.color = GCColor(red: 0.25, green: 0.03, blue: 0.05)
                case .layer2:
                    light.color = GCColor(red: 0.20, green: 0.78, blue: 0.96)
                case .active:
                    let (r, g, b) = palette.accent.rgbComponents
                    // Gentle intensity (~65%) so the controller lightbar blends smoothly without glaring
                    light.color = GCColor(red: max(0.08, r * 0.68), green: max(0.08, g * 0.68), blue: max(0.10, b * 0.68))
                }
            }
        }

        if let ds = controller.extendedGamepad as? GCDualSenseGamepad {
            let wantTriggers = config.adaptiveTriggers && !paused
            if wantTriggers != triggersActive || (wantTriggers && l2Held != lastL2Mode) {
                triggersActive = wantTriggers
                lastL2Mode = l2Held
                if !wantTriggers {
                    ds.leftTrigger.setModeOff()
                    ds.rightTrigger.setModeOff()
                } else {
                    ds.rightTrigger.setModeWeaponWithStartPosition(0.32, endPosition: 0.46, resistiveStrength: 0.42)
                    if l2Held {
                        ds.leftTrigger.setModeFeedbackWithStartPosition(0.28, resistiveStrength: 0.28)
                    } else {
                        ds.leftTrigger.setModeFeedbackWithStartPosition(0.36, resistiveStrength: 0.16)
                    }
                }
            }
        }
    }

    func playHaptic(_ kind: HapticPatternKind, config: ControllerConfig) {
        guard config.hapticsEnabled, let engine = hapticEngine else { return }
        do {
            try engine.start()
            let events: [CHHapticEvent]
            switch kind {
            case .tap:
                events = [
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.42),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.72),
                        ],
                        relativeTime: 0
                    )
                ]
            case .confirm:
                events = [
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.62),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.80),
                        ],
                        relativeTime: 0
                    )
                ]
            case .warning:
                events = [
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.78),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65),
                        ],
                        relativeTime: 0
                    ),
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.82),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.40),
                        ],
                        relativeTime: 0.09
                    ),
                ]
            case .modeToggle:
                events = [
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55),
                        ],
                        relativeTime: 0
                    ),
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.80),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85),
                        ],
                        relativeTime: 0.08
                    ),
                ]
            }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Haptics can transiently fail while controller wakes from sleep; ignore cleanly
        }
    }
}
