import AppKit
import Foundation
import GameController

private struct ButtonHoldTracker {
    var isDown = false
    var pressTime: TimeInterval = 0
    var longFired = false
    var chordSuppressed = false
    var startedWithL2 = false
}

private struct RepeatTracker {
    var isDown = false
    var pressTime: TimeInterval = 0
    var lastRepeatTime: TimeInterval = 0
}

final class ControllerEngine {
    static let pidFilePath = "/tmp/dualsense_ctrl.pid"
    static let statusFilePath = "/tmp/dualsense_ctrl.status.json"

    private var config: ControllerConfig
    private var palette: ThemePalette
    private var lastThemeMtime: Date?

    private let diagnostics = ActionDiagnostics()
    private let input: InputSynthesizer
    private let actions: SystemActions
    private let feedback = DualSenseFeedback()
    private let toast = ToastHud()
    private let cheatSheet = CheatSheetOverlay()

    private weak var activeController: GCController?
    private var pollTimer: DispatchSourceTimer?
    // Session counters survive controller switches; input age is scoped to the active controller.
    private var valueChangedCount: UInt64 = 0
    private var lastInputUptime: TimeInterval?
    private var tickCount: UInt64 = 0
    private var lastTickUptime: TimeInterval = 0
    private var lastAuxCheckTime: TimeInterval = 0
    private var lastStatusWriteTime: TimeInterval = 0
    private var lastPermissions = InputPermissionStatus(accessibilityTrusted: false, postEventAccess: false)
    private var lastInputAllowed: Bool { lastPermissions.canSynthesizeInput }
    private var warnedAccessibilityInSession = false
    private var isPaused = false
    private var supressR2UntilRelease = false

    // Stick & Touchpad state
    private var touchpadTouching = false
    private var lastTouchX: Float = 0
    private var lastTouchY: Float = 0

    // Analog triggers
    private var l2Down = false
    private var r2Down = false

    // Button states
    private var crossTracker = ButtonHoldTracker()
    private var circleTracker = ButtonHoldTracker()
    private var squareTracker = ButtonHoldTracker()
    private var triangleTracker = ButtonHoldTracker()
    private var l1Tracker = ButtonHoldTracker()
    private var r1Tracker = ButtonHoldTracker()
    private var l3Tracker = ButtonHoldTracker()
    private var r3Tracker = ButtonHoldTracker()
    private var touchpadClickTracker = ButtonHoldTracker()
    private var createTracker = ButtonHoldTracker()
    private var optionsTracker = ButtonHoldTracker()

    // Chord L3 + R3
    private var pauseChordActive = false

    // D-pad & Volume repeaters
    private var dpadUp = RepeatTracker()
    private var dpadDown = RepeatTracker()
    private var dpadLeft = RepeatTracker()
    private var dpadRight = RepeatTracker()
    private var lastVolumeRepeatTime: TimeInterval = 0

    private var observers: [NSObjectProtocol] = []

    init() {
        input = InputSynthesizer(diagnostics: diagnostics)
        actions = SystemActions(diagnostics: diagnostics)
        let cfg = ControllerConfig.load()
        cfg.saveDefaultIfMissing()
        self.config = cfg
        self.palette = ThemePalette.load()
        self.lastThemeMtime = ThemePalette.currentMtime()
        self.lastPermissions = input.permissionStatus()
    }

    func start() {
        logPermissions(input.permissionStatus())
        GCController.shouldMonitorBackgroundEvents = true

        let didConnect = NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let controller = note.object as? GCController {
                self?.attachController(controller)
            }
        }
        let didDisconnect = NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let controller = note.object as? GCController {
                self?.detachController(controller)
            }
        }
        observers = [didConnect, didDisconnect]

        GCController.startWirelessControllerDiscovery(completionHandler: nil)

        if let existing = pickPreferredController() {
            attachController(existing)
        } else {
            writeStatusSnapshot()
        }
    }

    func shutdown() {
        activeController?.extendedGamepad?.valueChangedHandler = nil
        stopPollTimer()
        input.releaseLeftMouseIfDown()
        feedback.detach()
        cheatSheet.hide()
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        try? FileManager.default.removeItem(atPath: Self.statusFilePath)
    }

    func toggleCheatSheetFromSignal() {
        cheatSheet.toggle(status: makeStatusSnapshot(), palette: palette)
    }

    func togglePauseFromSignal() {
        togglePauseMode()
    }

    private func pickPreferredController() -> GCController? {
        let all = GCController.controllers()
        return all.first(where: { $0.extendedGamepad is GCDualSenseGamepad }) ?? all.first(where: { $0.extendedGamepad != nil })
    }

    private func attachController(_ controller: GCController) {
        guard controller.extendedGamepad != nil else { return }
        if activeController === controller { return }

        input.releaseLeftMouseIfDown()
        resetAllTrackers()

        activeController?.extendedGamepad?.valueChangedHandler = nil
        activeController = controller
        lastInputUptime = nil
        // Serialize callbacks with polling and status writes, including while the app is in the background.
        controller.handlerQueue = .main
        controller.extendedGamepad?.valueChangedHandler = { [weak self, weak controller] _, _ in
            guard let self, let controller, self.activeController === controller else { return }
            self.valueChangedCount += 1
            self.lastInputUptime = ProcessInfo.processInfo.systemUptime
        }
        lastPermissions = input.permissionStatus()
        feedback.attach(to: controller, config: config, palette: palette, paused: isPaused, l2Held: false)
        feedback.playHaptic(.modeToggle, config: config)

        let name = controller.vendorName ?? "DualSense"
        if !lastInputAllowed {
            toast.show(message: "\(name): нужен доступ Accessibility", palette: palette, accentColor: .systemOrange)
        } else {
            toast.show(message: "\(name) подключён (Options — шпаргалка)", palette: palette)
        }

        startPollTimer()
        writeStatusSnapshot()
    }

    private func detachController(_ controller: GCController) {
        guard activeController === controller else { return }
        controller.extendedGamepad?.valueChangedHandler = nil
        lastInputUptime = nil
        stopPollTimer()
        input.releaseLeftMouseIfDown()
        input.resetAccumulators()
        resetAllTrackers()
        feedback.detach()
        activeController = nil

        if let fallback = pickPreferredController() {
            attachController(fallback)
        } else {
            toast.show(message: "DualSense отключён", palette: palette, accentColor: .systemGray)
            writeStatusSnapshot()
        }
    }

    private func startPollTimer() {
        stopPollTimer()
        lastTickUptime = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .nanoseconds(8_333_333), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        pollTimer = timer
        timer.resume()
    }

    private func stopPollTimer() {
        pollTimer?.cancel()
        pollTimer = nil
    }

    private func tick() {
        guard let controller = activeController, let gp = controller.extendedGamepad else {
            stopPollTimer()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        tickCount += 1
        let dt = min(max(now - lastTickUptime, 0.001), 0.05)
        lastTickUptime = now

        if now - lastAuxCheckTime >= 2.0 {
            lastAuxCheckTime = now
            pollSystemAndTheme(now: now)
        }

        // Sample L2 BEFORE chord/options handlers so same-frame L2+Options/L3 sees current L2 state
        let l2Val = gp.leftTrigger.value
        if !l2Down && l2Val > 0.42 {
            l2Down = true
            if !isPaused {
                feedback.playHaptic(.tap, config: config)
            }
        } else if l2Down && l2Val < 0.30 {
            l2Down = false
        }

        // L3 + R3 simultaneous chord & Options always work so the user can toggle Pause or HUD even in Game Mode
        let l3Pressed = gp.leftThumbstickButton?.isPressed ?? false
        let r3Pressed = gp.rightThumbstickButton?.isPressed ?? false
        let optPressed = gp.buttonMenu.isPressed

        handlePauseChordAndSticksButtons(l3Pressed: l3Pressed, r3Pressed: r3Pressed, gp: gp, now: now)
        handleOptionsButton(pressed: optPressed, now: now)

        if isPaused {
            feedback.syncVisualState(config: config, palette: palette, paused: true, l2Held: false)
            return
        }

        feedback.syncVisualState(config: config, palette: palette, paused: false, l2Held: l2Down)

        handleR2ClickOrDrag(r2Value: gp.rightTrigger.value)
        handleLeftStickCursor(x: gp.leftThumbstick.xAxis.value, y: gp.leftThumbstick.yAxis.value, dt: dt)
        if let ds = gp as? GCDualSenseGamepad {
            handleTouchpad(ds: ds)
            handleTouchpadClick(pressed: ds.touchpadButton.isPressed, now: now)
        }

        handleRightStick(x: gp.rightThumbstick.xAxis.value, y: gp.rightThumbstick.yAxis.value, dt: dt, now: now)
        handleCrossButton(pressed: gp.buttonA.isPressed, now: now)
        handleCircleButton(pressed: gp.buttonB.isPressed, now: now)
        handleSquareButton(pressed: gp.buttonX.isPressed, now: now)
        handleTriangleButton(pressed: gp.buttonY.isPressed, now: now)
        handleShoulders(l1Pressed: gp.leftShoulder.isPressed, r1Pressed: gp.rightShoulder.isPressed, now: now)
        handleCreateButton(pressed: gp.buttonOptions?.isPressed ?? false, now: now)
        handleDPad(gp.dpad, now: now)
    }

    private func pollSystemAndTheme(now: TimeInterval) {
        let permissions = input.permissionStatus()
        if permissions != lastPermissions {
            lastPermissions = permissions
            logPermissions(permissions)
            if permissions.canSynthesizeInput {
                try? FileManager.default.removeItem(atPath: "/tmp/dualsense_ctrl.ax_respawn")
                warnedAccessibilityInSession = false
                input.flushPendingMouseReleaseIfNeeded()
                toast.show(message: "Доступ Accessibility получен", palette: palette, accentColor: .systemGreen)
            } else {
                input.releaseLeftMouseIfDown()
                if permissions.accessibilityTrusted && !permissions.postEventAccess {
                    _ = CGRequestPostEventAccess()
                    if !CGPreflightPostEventAccess() && shouldRespawnForPostEventCache() {
                        fputs("DualSenseCtrl: Accessibility granted while running; respawning once so CoreGraphics refreshes PostEventAccess\n", stderr)
                        try? "1".write(toFile: "/tmp/dualsense_ctrl.ax_respawn", atomically: true, encoding: .utf8)
                        shutdown()
                        exit(75)
                    }
                }
            }
            cheatSheet.updateIfVisible(status: makeStatusSnapshot(), palette: palette)
            writeStatusSnapshot()
        }

        if let mtime = ThemePalette.currentMtime(), mtime != lastThemeMtime {
            lastThemeMtime = mtime
            palette = ThemePalette.load()
            feedback.syncVisualState(config: config, palette: palette, paused: isPaused, l2Held: l2Down)
            cheatSheet.updateIfVisible(status: makeStatusSnapshot(), palette: palette)
        }

        if now - lastStatusWriteTime >= 5.0 {
            lastStatusWriteTime = now
            writeStatusSnapshot()
        }
    }

    private func togglePauseMode() {
        isPaused.toggle()
        input.releaseLeftMouseIfDown()
        input.resetAccumulators()
        l2Down = false
        r2Down = false
        touchpadTouching = false
        suppressPendingButtonsAcrossPauseChange(now: ProcessInfo.processInfo.systemUptime)

        feedback.syncVisualState(config: config, palette: palette, paused: isPaused, l2Held: false)
        feedback.playHaptic(.modeToggle, config: config)
        toast.show(
            message: isPaused ? "DualSense: Пауза (игровой режим)" : "DualSense: Активен",
            palette: palette,
            accentColor: isPaused ? .systemRed : .systemGreen
        )
        cheatSheet.updateIfVisible(status: makeStatusSnapshot(), palette: palette)
        writeStatusSnapshot()
    }

    private func suppressPendingButtonsAcrossPauseChange(now: TimeInterval) {
        if isPaused {
            // Clear pending actions immediately when entering pause; chord/options remain active separately
            crossTracker = ButtonHoldTracker()
            circleTracker = ButtonHoldTracker()
            squareTracker = ButtonHoldTracker()
            triangleTracker = ButtonHoldTracker()
            l1Tracker = ButtonHoldTracker()
            r1Tracker = ButtonHoldTracker()
            touchpadClickTracker = ButtonHoldTracker()
            createTracker = ButtonHoldTracker()
            dpadUp = RepeatTracker()
            dpadDown = RepeatTracker()
            dpadLeft = RepeatTracker()
            dpadRight = RepeatTracker()
            supressR2UntilRelease = false
            return
        }

        // Resuming from pause: any button already physically held must be released before firing a new action
        guard let gp = activeController?.extendedGamepad else { return }
        func primeSuppressed(_ isPressed: Bool) -> ButtonHoldTracker {
            isPressed
                ? ButtonHoldTracker(isDown: true, pressTime: now, longFired: true, chordSuppressed: true, startedWithL2: false)
                : ButtonHoldTracker()
        }
        crossTracker = primeSuppressed(gp.buttonA.isPressed)
        circleTracker = primeSuppressed(gp.buttonB.isPressed)
        squareTracker = primeSuppressed(gp.buttonX.isPressed)
        triangleTracker = primeSuppressed(gp.buttonY.isPressed)
        l1Tracker = primeSuppressed(gp.leftShoulder.isPressed)
        r1Tracker = primeSuppressed(gp.rightShoulder.isPressed)
        l3Tracker = primeSuppressed(gp.leftThumbstickButton?.isPressed ?? false)
        r3Tracker = primeSuppressed(gp.rightThumbstickButton?.isPressed ?? false)
        optionsTracker = primeSuppressed(gp.buttonMenu.isPressed)
        createTracker = primeSuppressed(gp.buttonOptions?.isPressed ?? false)
        if let ds = gp as? GCDualSenseGamepad {
            touchpadClickTracker = primeSuppressed(ds.touchpadButton.isPressed)
            let rawX = ds.touchpadPrimary.xAxis.value
            let rawY = ds.touchpadPrimary.yAxis.value
            if abs(rawX) > 0.0001 || abs(rawY) > 0.0001 {
                touchpadTouching = true
                lastTouchX = rawX
                lastTouchY = rawY
            }
        }
        supressR2UntilRelease = gp.rightTrigger.value > 0.30
    }

    private func shouldRespawnForPostEventCache() -> Bool {
        let marker = "/tmp/dualsense_ctrl.ax_respawn"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: marker),
              let mtime = attrs[.modificationDate] as? Date else {
            return true
        }
        return Date().timeIntervalSince(mtime) > 60.0
    }

    private func warnIfAccessibilityMissing() {
        guard !lastInputAllowed, !warnedAccessibilityInSession else { return }
        warnedAccessibilityInSession = true
        toast.show(message: "Включи DualSenseCtrl в Accessibility", palette: palette, accentColor: .systemOrange)
    }

    // MARK: - Analog Sticks & Touchpad

    private func handleLeftStickCursor(x rawX: Float, y rawY: Float, dt: Double) {
        let x = Double(rawX)
        let y = Double(rawY)
        let mag = hypot(x, y)
        guard mag > config.cursorDeadzone else { return }

        warnIfAccessibilityMissing()

        let speed = InputSynthesizer.responseSpeed(
            magnitude: mag, deadzone: config.cursorDeadzone, exponent: config.cursorExponent,
            maxSpeed: config.cursorMaxSpeed, speedMultiplier: l2Down ? config.fineSpeedMultiplier : 1
        )

        let dirX = x / mag
        let dirY = -y / mag // GameController +Y is up; Quartz +Y is down
        input.moveCursor(dx: dirX * speed * dt, dy: dirY * speed * dt)
    }

    private func handleTouchpad(ds: GCDualSenseGamepad) {
        let rawX = ds.touchpadPrimary.xAxis.value
        let rawY = ds.touchpadPrimary.yAxis.value
        let active = abs(rawX) > 0.0001 || abs(rawY) > 0.0001

        if !active {
            touchpadTouching = false
            return
        }
        if !touchpadTouching {
            touchpadTouching = true
            lastTouchX = rawX
            lastTouchY = rawY
            return
        }

        let deltaX = Double(rawX - lastTouchX)
        let deltaY = Double(-(rawY - lastTouchY))
        lastTouchX = rawX
        lastTouchY = rawY

        // Guard against lift/palm jumps exceeding half the touchpad surface in one frame
        if hypot(deltaX, deltaY) < 0.35 {
            warnIfAccessibilityMissing()
            let scale = config.touchpadSensitivity * (l2Down ? config.fineSpeedMultiplier : 1.0)
            input.moveCursor(dx: deltaX * scale, dy: deltaY * scale)
        }
    }

    private func handleRightStick(x rawX: Float, y rawY: Float, dt: Double, now: TimeInterval) {
        let x = Double(rawX)
        let y = Double(rawY)

        if l2Down {
            // L2 + R-Stick Y controls system volume cleanly via audio_vol
            if abs(y) > 0.50 && (now - lastVolumeRepeatTime >= 0.11) {
                lastVolumeRepeatTime = now
                actions.adjustVolume(up: y > 0)
            }
            return
        }

        let mag = hypot(x, y)
        guard mag > config.scrollDeadzone else { return }

        warnIfAccessibilityMissing()

        let speed = InputSynthesizer.responseSpeed(
            magnitude: mag, deadzone: config.scrollDeadzone, exponent: 1.7, maxSpeed: config.scrollMaxSpeed
        )
        let dirX = x / mag
        let ySign = config.invertScrollY ? -1.0 : 1.0
        let dirY = (y / mag) * ySign
        input.scroll(dx: dirX * speed * dt, dy: dirY * speed * dt)
    }

    private func handleR2ClickOrDrag(r2Value: Float) {
        if supressR2UntilRelease {
            if r2Value < 0.30 {
                supressR2UntilRelease = false
            }
            return
        }
        if !r2Down && r2Value > 0.42 {
            r2Down = true
            warnIfAccessibilityMissing()
            input.pressLeftMouse(owner: .r2)
        } else if r2Down && r2Value < 0.30 {
            r2Down = false
            input.releaseLeftMouse(owner: .r2)
        }
    }

    // MARK: - Buttons & Chords

    private func handlePauseChordAndSticksButtons(l3Pressed: Bool, r3Pressed: Bool, gp: GCExtendedGamepad, now: TimeInterval) {
        // Track state transitions for L3 & R3
        if l3Pressed && !l3Tracker.isDown {
            l3Tracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
        }
        if r3Pressed && !r3Tracker.isDown {
            r3Tracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
        }

        // Simultaneous L3 + R3 toggles Game Mode / Pause
        if l3Tracker.isDown && r3Tracker.isDown && !pauseChordActive {
            if abs(l3Tracker.pressTime - r3Tracker.pressTime) <= 0.25 {
                pauseChordActive = true
                l3Tracker.chordSuppressed = true
                r3Tracker.chordSuppressed = true
                togglePauseMode()
            }
        }
        if !l3Pressed && !r3Pressed {
            pauseChordActive = false
        }

        if !l3Pressed && l3Tracker.isDown {
            let suppressed = l3Tracker.chordSuppressed
            let useL2 = l3Tracker.startedWithL2
            l3Tracker.isDown = false
            if !suppressed && !isPaused {
                if useL2 {
                    feedback.playHaptic(.tap, config: config)
                    actions.smartBalance { [weak self] msg in self?.showToast(msg) }
                } else {
                    warnIfAccessibilityMissing()
                    input.middleClick()
                }
            }
        }

        if !r3Pressed && r3Tracker.isDown {
            let suppressed = r3Tracker.chordSuppressed
            let useL2 = r3Tracker.startedWithL2
            r3Tracker.isDown = false
            if !suppressed && !isPaused {
                feedback.playHaptic(.tap, config: config)
                if useL2 {
                    actions.toggleMute()
                } else {
                    actions.togglePlayPause { [weak self] msg in self?.showToast(msg) }
                }
            }
        }
    }

    private func handleOptionsButton(pressed: Bool, now: TimeInterval) {
        if pressed && !optionsTracker.isDown {
            optionsTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down && !isPaused)
        } else if pressed && optionsTracker.isDown && !optionsTracker.longFired {
            if !optionsTracker.startedWithL2 && (now - optionsTracker.pressTime >= config.pauseLongPressDuration) {
                optionsTracker.longFired = true
                togglePauseMode()
            }
        } else if !pressed && optionsTracker.isDown {
            let longFired = optionsTracker.longFired
            let useL2 = optionsTracker.startedWithL2
            optionsTracker.isDown = false
            if !longFired {
                feedback.playHaptic(.tap, config: config)
                if useL2 && !isPaused {
                    actions.togglePowerMenu()
                } else {
                    cheatSheet.toggle(status: makeStatusSnapshot(), palette: palette)
                }
            }
        }
    }

    private func handleCrossButton(pressed: Bool, now: TimeInterval) {
        if pressed && !crossTracker.isDown {
            crossTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
            if l2Down {
                feedback.playHaptic(.confirm, config: config)
                actions.smartZoom { [weak self] msg in self?.showToast(msg) }
            } else if cheatSheet.isVisible || actions.isModalMenuActive() {
                warnIfAccessibilityMissing()
                input.sendKey(.return)
            } else {
                warnIfAccessibilityMissing()
                input.pressLeftMouse(owner: .cross)
            }
        } else if !pressed && crossTracker.isDown {
            let useL2 = crossTracker.startedWithL2
            crossTracker.isDown = false
            if !useL2 {
                input.releaseLeftMouse(owner: .cross)
            }
        }
    }

    private func handleCircleButton(pressed: Bool, now: TimeInterval) {
        if pressed && !circleTracker.isDown {
            circleTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
        } else if pressed && circleTracker.isDown && !circleTracker.longFired {
            let threshold = circleTracker.startedWithL2 ? 0.52 : config.longPressDuration
            if now - circleTracker.pressTime >= threshold {
                circleTracker.longFired = true
                feedback.playHaptic(.confirm, config: config)
                if circleTracker.startedWithL2 {
                    actions.restoreMinimizedWindow { [weak self] msg in self?.showToast(msg) }
                } else {
                    warnIfAccessibilityMissing()
                    input.sendKey(.leftArrow, flags: .maskCommand)
                    showToast("Назад")
                }
            }
        } else if !pressed && circleTracker.isDown {
            let longFired = circleTracker.longFired
            let useL2 = circleTracker.startedWithL2
            circleTracker.isDown = false
            if !longFired {
                if useL2 {
                    feedback.playHaptic(.tap, config: config)
                    actions.minimizeWindow { [weak self] msg in self?.showToast(msg) }
                } else if cheatSheet.isVisible {
                    cheatSheet.hide()
                } else {
                    warnIfAccessibilityMissing()
                    input.sendKey(.escape)
                }
            }
        }
    }

    private func handleSquareButton(pressed: Bool, now: TimeInterval) {
        if pressed && !squareTracker.isDown {
            squareTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
        } else if pressed && squareTracker.isDown && !squareTracker.longFired {
            let threshold = squareTracker.startedWithL2 ? config.quitLongPressDuration : config.longPressDuration
            if now - squareTracker.pressTime >= threshold {
                squareTracker.longFired = true
                if squareTracker.startedWithL2 {
                    feedback.playHaptic(.warning, config: config)
                    actions.quitFrontmostApp { [weak self] msg in self?.showToast(msg) }
                } else {
                    feedback.playHaptic(.tap, config: config)
                    warnIfAccessibilityMissing()
                    input.sendKey(.space)
                }
            }
        } else if !pressed && squareTracker.isDown {
            let longFired = squareTracker.longFired
            let useL2 = squareTracker.startedWithL2
            squareTracker.isDown = false
            if !longFired {
                if useL2 {
                    feedback.playHaptic(.tap, config: config)
                    actions.closeWindowOrTab(input: input) { [weak self] msg in self?.showToast(msg) }
                } else {
                    warnIfAccessibilityMissing()
                    input.rightClick()
                }
            }
        }
    }

    private func handleTriangleButton(pressed: Bool, now: TimeInterval) {
        if pressed && !triangleTracker.isDown {
            triangleTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
        } else if pressed && triangleTracker.isDown && !triangleTracker.longFired {
            if now - triangleTracker.pressTime >= config.longPressDuration {
                triangleTracker.longFired = true
                feedback.playHaptic(.confirm, config: config)
                warnIfAccessibilityMissing()
                input.sendKey(.t, flags: [.maskCommand, .maskShift])
                showToast("Вкладка восстановлена")
            }
        } else if !pressed && triangleTracker.isDown {
            let longFired = triangleTracker.longFired
            let useL2 = triangleTracker.startedWithL2
            triangleTracker.isDown = false
            if !longFired {
                feedback.playHaptic(.tap, config: config)
                if useL2 {
                    actions.toggleFloat { [weak self] msg in self?.showToast(msg) }
                } else {
                    warnIfAccessibilityMissing()
                    input.sendKey(.t, flags: .maskCommand)
                    showToast("Новая вкладка")
                }
            }
        }
    }

    private func handleShoulders(l1Pressed: Bool, r1Pressed: Bool, now: TimeInterval) {
        if l1Pressed && !l1Tracker.isDown {
            l1Tracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
            feedback.playHaptic(.tap, config: config)
            if l2Down {
                actions.focusSpace(delta: -1) { [weak self] msg in self?.showToast(msg) }
            } else {
                warnIfAccessibilityMissing()
                input.sendKey(.tab, flags: [.maskControl, .maskShift])
            }
        } else if !l1Pressed {
            l1Tracker.isDown = false
        }

        if r1Pressed && !r1Tracker.isDown {
            r1Tracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
            feedback.playHaptic(.tap, config: config)
            if l2Down {
                actions.focusSpace(delta: 1) { [weak self] msg in self?.showToast(msg) }
            } else {
                warnIfAccessibilityMissing()
                input.sendKey(.tab, flags: .maskControl)
            }
        } else if !r1Pressed {
            r1Tracker.isDown = false
        }
    }

    private func handleTouchpadClick(pressed: Bool, now: TimeInterval) {
        if pressed && !touchpadClickTracker.isDown {
            touchpadClickTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
            feedback.playHaptic(.tap, config: config)
            if l2Down {
                actions.toggleWallpaperGallery()
            } else {
                actions.toggleLauncher { [weak self] msg in self?.showToast(msg) }
            }
        } else if !pressed {
            touchpadClickTracker.isDown = false
        }
    }

    private func handleCreateButton(pressed: Bool, now: TimeInterval) {
        if pressed && !createTracker.isDown {
            createTracker = ButtonHoldTracker(isDown: true, pressTime: now, longFired: false, chordSuppressed: false, startedWithL2: l2Down)
        } else if pressed && createTracker.isDown && !createTracker.longFired {
            if createTracker.startedWithL2 && (now - createTracker.pressTime >= config.longPressDuration) {
                createTracker.longFired = true
                feedback.playHaptic(.confirm, config: config)
                actions.runOcr()
            }
        } else if !pressed && createTracker.isDown {
            let longFired = createTracker.longFired
            let useL2 = createTracker.startedWithL2
            createTracker.isDown = false
            if !longFired {
                feedback.playHaptic(.tap, config: config)
                warnIfAccessibilityMissing()
                if useL2 {
                    input.sendKey(.rightArrow, flags: .maskCommand)
                    showToast("Вперёд")
                } else {
                    input.sendKey(.leftArrow, flags: .maskCommand)
                    showToast("Назад")
                }
            }
        }
    }

    private func handleDPad(_ dpad: GCControllerDirectionPad, now: TimeInterval) {
        stepDirection(pressed: dpad.up.isPressed, tracker: &dpadUp, now: now) {
            if l2Down { actions.focusWindow("north") } else { warnIfAccessibilityMissing(); input.sendKey(.upArrow) }
        }
        stepDirection(pressed: dpad.down.isPressed, tracker: &dpadDown, now: now) {
            if l2Down { actions.focusWindow("south") } else { warnIfAccessibilityMissing(); input.sendKey(.downArrow) }
        }
        stepDirection(pressed: dpad.left.isPressed, tracker: &dpadLeft, now: now) {
            if l2Down { actions.focusWindow("west") } else { warnIfAccessibilityMissing(); input.sendKey(.leftArrow) }
        }
        stepDirection(pressed: dpad.right.isPressed, tracker: &dpadRight, now: now) {
            if l2Down { actions.focusWindow("east") } else { warnIfAccessibilityMissing(); input.sendKey(.rightArrow) }
        }
    }

    private func stepDirection(pressed: Bool, tracker: inout RepeatTracker, now: TimeInterval, action: () -> Void) {
        if pressed && !tracker.isDown {
            tracker.isDown = true
            tracker.pressTime = now
            tracker.lastRepeatTime = now
            action()
        } else if pressed && tracker.isDown {
            let elapsed = now - tracker.pressTime
            let interval = l2Down ? 0.22 : 0.075
            if elapsed >= 0.32 && (now - tracker.lastRepeatTime >= interval) {
                tracker.lastRepeatTime = now
                action()
            }
        } else if !pressed {
            tracker.isDown = false
        }
    }

    // MARK: - Helpers

    private func showToast(_ msg: String) {
        // SystemActions completions also arrive from its background subprocess queue.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.toast.show(message: msg, palette: self.palette)
        }
    }

    private func resetAllTrackers() {
        l2Down = false
        r2Down = false
        touchpadTouching = false
        pauseChordActive = false
        crossTracker = ButtonHoldTracker()
        circleTracker = ButtonHoldTracker()
        squareTracker = ButtonHoldTracker()
        triangleTracker = ButtonHoldTracker()
        l1Tracker = ButtonHoldTracker()
        r1Tracker = ButtonHoldTracker()
        l3Tracker = ButtonHoldTracker()
        r3Tracker = ButtonHoldTracker()
        touchpadClickTracker = ButtonHoldTracker()
        createTracker = ButtonHoldTracker()
        optionsTracker = ButtonHoldTracker()
        dpadUp = RepeatTracker()
        dpadDown = RepeatTracker()
        dpadLeft = RepeatTracker()
        dpadRight = RepeatTracker()
    }

    private func makeStatusSnapshot() -> ControllerStatusSnapshot {
        let controller = activeController
        var batteryPct: Int? = nil
        if let bat = controller?.battery, bat.batteryState != .unknown, bat.batteryLevel > 0 {
            batteryPct = Int((bat.batteryLevel * 100.0).rounded())
        }
        return ControllerStatusSnapshot(
            connected: controller != nil,
            controllerName: controller?.vendorName ?? "None",
            paused: isPaused,
            accessibilityTrusted: input.isAccessibilityTrusted(prompt: false),
            batteryLevel: batteryPct
        )
    }

    private func logPermissions(_ permissions: InputPermissionStatus) {
        fputs("DualSenseCtrl permissions: accessibilityTrusted=\(permissions.accessibilityTrusted) postEventAccess=\(permissions.postEventAccess) appPath=\(Bundle.main.bundlePath) executablePath=\(Bundle.main.executablePath ?? "unknown") pid=\(getpid()) ppid=\(getppid())\n", stderr)
    }

    private func writeStatusSnapshot() {
        let snap = makeStatusSnapshot()
        let permissions = input.permissionStatus()
        var dict: [String: Any] = [
            "pid": getpid(),
            "connected": snap.connected,
            "controller": snap.controllerName,
            "paused": snap.paused,
            "accessibilityTrusted": permissions.accessibilityTrusted,
            "postEventAccess": permissions.postEventAccess,
            "appPath": Bundle.main.bundlePath,
            "executablePath": Bundle.main.executablePath ?? "unknown",
            "parentPid": getppid(),
            "lastAction": diagnostics.lastAction,
            "configPath": ControllerConfig.configPath,
            "valueChangedCount": valueChangedCount,
            "lastInputAgeSec": lastInputUptime.map { max(0, ProcessInfo.processInfo.systemUptime - $0) } as Any? ?? NSNull(),
            "tickCount": tickCount,
            "blockedByAccessibilityCount": input.blockedByAccessibilityCount,
        ]
        if let bat = snap.batteryLevel {
            dict["batteryPercent"] = bat
        }
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: Self.statusFilePath), options: .atomic)
        }
    }
}
