import AppKit
import Foundation
import QuartzCore

final class ToastHud {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var dotView: NSView?
    private var tintView: NSView?
    private var dismissTimer: Timer?

    func show(message: String, palette: ThemePalette, accentColor: NSColor? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.presentOnMain(message: message, palette: palette, accentColor: accentColor ?? palette.accent)
        }
    }

    private func presentOnMain(message: String, palette: ThemePalette, accentColor: NSColor) {
        dismissTimer?.invalidate()

        if panel == nil {
            buildPanel()
        }
        guard let panel, let label, let dotView, let tintView else { return }

        label.stringValue = message
        label.textColor = NSColor.white.withAlphaComponent(0.96)
        dotView.layer?.backgroundColor = accentColor.cgColor

        tintView.layer?.borderColor = palette.accentLight.withAlphaComponent(0.26).cgColor
        tintView.layer?.backgroundColor = palette.bg.withAlphaComponent(0.76).cgColor

        label.sizeToFit()
        let width = min(max(label.frame.width + 46, 170), 420)
        let height: CGFloat = 36

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let x = visible.midX - width / 2.0
        let y = visible.maxY - height - 18.0

        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }

        dismissTimer = Timer.scheduledTimer(withTimeInterval: 1.45, repeats: false) { [weak self] _ in
            guard let panel = self?.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0
            }, completionHandler: {
                if panel.alphaValue < 0.05 {
                    panel.orderOut(nil)
                }
            })
        }
    }

    private func buildPanel() {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let root = NSView(frame: p.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        root.wantsLayer = true
        root.layer?.cornerRadius = 18
        root.layer?.masksToBounds = true

        let blur = NSVisualEffectView(frame: root.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        root.addSubview(blur)

        let tint = NSView(frame: root.bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.cornerRadius = 18
        tint.layer?.borderWidth = 1.0
        root.addSubview(tint)

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false

        let tf = NSTextField(labelWithString: "")
        tf.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        tf.lineBreakMode = .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(dot)
        root.addSubview(tf)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            dot.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            tf.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 9),
            tf.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            tf.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])

        p.contentView = root
        panel = p
        label = tf
        dotView = dot
        tintView = tint
    }
}

struct ControllerStatusSnapshot {
    let connected: Bool
    let controllerName: String
    let paused: Bool
    let accessibilityTrusted: Bool
    let batteryLevel: Int?
}

final class CheatSheetOverlay {
    private var panel: NSPanel?
    private var tintView: NSView?
    private var statusLabel: NSTextField?
    private var rowsContainer: NSStackView?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func hide() {
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.panel, panel.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        }
    }

    func toggle(status: ControllerStatusSnapshot, palette: ThemePalette) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.panel?.isVisible == true {
                self.hide()
            } else {
                self.show(status: status, palette: palette)
            }
        }
    }

    func updateIfVisible(status: ControllerStatusSnapshot, palette: ThemePalette) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            self.applyStatus(status: status, palette: palette)
        }
    }

    private func show(status: ControllerStatusSnapshot, palette: ThemePalette) {
        if panel == nil {
            buildPanel(palette: palette)
        }
        applyStatus(status: status, palette: palette)
        guard let panel else { return }

        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = panel.frame.size
        let origin = NSPoint(x: frame.midX - size.width / 2.0, y: frame.midY - size.height / 2.0)
        panel.setFrameOrigin(origin)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 1
        }
    }

    private func applyStatus(status: ControllerStatusSnapshot, palette: ThemePalette) {
        tintView?.layer?.borderColor = palette.accentLight.withAlphaComponent(0.28).cgColor
        tintView?.layer?.backgroundColor = palette.bg.withAlphaComponent(0.80).cgColor

        let modeText = status.paused ? "Пауза (Игровой режим)" : "Активен"
        let axText = status.accessibilityTrusted ? "Accessibility: OK" : "Требуется Accessibility"
        let batText = status.batteryLevel.map { " · Батарея \($0)%" } ?? ""
        let devText = status.connected ? status.controllerName : "Контроллер не подключён"
        statusLabel?.stringValue = "\(devText) · \(modeText) · \(axText)\(batText)"
        statusLabel?.textColor = status.accessibilityTrusted
            ? palette.accentLight.withAlphaComponent(0.90)
            : NSColor.systemOrange.withAlphaComponent(0.95)
    }

    private func buildPanel(palette: ThemePalette) {
        let width: CGFloat = 780
        let height: CGFloat = 536

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.level = .floating
        p.ignoresMouseEvents = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let root = NSView(frame: p.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        root.wantsLayer = true
        root.layer?.cornerRadius = 18
        root.layer?.masksToBounds = true

        let blur = NSVisualEffectView(frame: root.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        root.addSubview(blur)

        let tint = NSView(frame: root.bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.cornerRadius = 18
        tint.layer?.borderWidth = 1.2
        root.addSubview(tint)

        let title = NSTextField(labelWithString: "DualSense · Управление macOS")
        title.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        title.textColor = .white
        title.translatesAutoresizingMaskIntoConstraints = false

        let status = NSTextField(labelWithString: "")
        status.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        status.lineBreakMode = .byTruncatingTail
        status.translatesAutoresizingMaskIntoConstraints = false

        let baseCol = makeColumn(
            heading: "Базовый режим (курсор, поиск и браузер)",
            palette: palette,
            items: [
                ("L-Stick / Touchpad", "Плавный курсор мыши"),
                ("R-Stick", "Прокрутка страниц (вверх/вниз/вбок)"),
                ("R2 / ✕", "Левый клик / Удерживать для перетаскивания"),
                ("□ (тап / удерж.)", "Правый клик  |  Пробел (пауза YouTube)"),
                ("○ (тап / удерж.)", "Esc / Закрыть  |  Назад в браузере"),
                ("△ (тап / удерж.)", "Новая вкладка (⌘T)  |  Вернуть (⇧⌘T)"),
                ("L1 / R1", "Предыдущая / Следующая вкладка"),
                ("D-Pad", "Стрелки ↑ ↓ ← → (навигация в меню)"),
                ("L3 / R3", "Средний клик  |  Медиа Play / Pause"),
                ("Touchpad Click", "Открыть / закрыть поиск приложений (launcher)"),
                ("Create / Options", "Назад  |  Шпаргалка (удерж. 0.85с — пауза)"),
                ("L3 + R3 вместе", "Включить / выключить Игровой режим (пауза)"),
            ]
        )

        let l2Col = makeColumn(
            heading: "Зажать L2 (окна, yabai и система)",
            palette: palette,
            items: [
                ("L2 + L-Stick", "Точный медленный курсор (0.35×)"),
                ("L2 + R-Stick ↑ / ↓", "Громкость системы вверх / вниз"),
                ("L2 + R3", "Вкл / выкл звук (Mute)"),
                ("L2 + L1 / R1", "Предыдущий / Следующий рабочий стол"),
                ("L2 + D-Pad", "Фокус окна (yabai ← ↓ ↑ →)"),
                ("L2 + ✕", "Zoom окна (Alt + F)"),
                ("L2 + ○ (тап / удерж.)", "Скрыть окно (Alt+N)  |  Восстановить"),
                ("L2 + □ (тап / удерж.)", "Закрыть вкладку/окно  |  Quit приложение"),
                ("L2 + △ (тап / удерж.)", "Float / Tile  |  Вернуть вкладку (⇧⌘T)"),
                ("L2 + L3", "Баланс окон (Alt + B)"),
                ("L2 + Touchpad", "3D галерея обоев (Alt + G)"),
                ("L2 + Create (тап/удерж.)", "Вперёд в браузере  |  OCR текста (⇧Alt+O)"),
                ("L2 + Options", "PowerMenu (Lock / Sleep / Restart / Off)"),
            ]
        )

        let columns = NSStackView(views: [baseCol, l2Col])
        columns.orientation = .horizontal
        columns.distribution = .fillEqually
        columns.alignment = .top
        columns.spacing = 22
        columns.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSTextField(labelWithString: "Нажми Options или ○, чтобы скрыть эту подсказку")
        footer.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        footer.textColor = NSColor.white.withAlphaComponent(0.62)
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(title)
        root.addSubview(status)
        root.addSubview(columns)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            status.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            columns.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 16),
            columns.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            columns.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            footer.centerXAnchor.constraint(equalTo: root.centerXAnchor),
        ])

        p.contentView = root
        panel = p
        tintView = tint
        statusLabel = status
        rowsContainer = columns
    }

    private func makeColumn(heading: String, palette: ThemePalette, items: [(String, String)]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6

        let header = NSTextField(labelWithString: heading)
        header.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        header.textColor = palette.accentLight
        stack.addArrangedSubview(header)
        stack.setCustomSpacing(10, after: header)

        for (keyText, descText) in items {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8

            let pill = NSView()
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 5
            pill.layer?.backgroundColor = palette.accent.withAlphaComponent(0.16).cgColor
            pill.layer?.borderWidth = 0.75
            pill.layer?.borderColor = palette.accent.withAlphaComponent(0.32).cgColor
            pill.translatesAutoresizingMaskIntoConstraints = false

            let keyLabel = NSTextField(labelWithString: keyText)
            keyLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
            keyLabel.textColor = palette.accentLight
            keyLabel.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(keyLabel)
            NSLayoutConstraint.activate([
                keyLabel.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
                keyLabel.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
                keyLabel.topAnchor.constraint(equalTo: pill.topAnchor, constant: 2),
                keyLabel.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -2),
                pill.widthAnchor.constraint(greaterThanOrEqualToConstant: 132),
            ])

            let descLabel = NSTextField(labelWithString: descText)
            descLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            descLabel.textColor = NSColor.white.withAlphaComponent(0.88)
            descLabel.lineBreakMode = .byTruncatingTail

            row.addArrangedSubview(pill)
            row.addArrangedSubview(descLabel)
            stack.addArrangedSubview(row)
        }
        return stack
    }
}
