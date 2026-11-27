import AppKit
import Carbon
import QuartzCore

enum BarPopupMode: String {
    case cpu
    case ram
    case battery
    case weather
    case volume
    case media
    case keyboard
    case theme
    case opacity

    var preferredSize: NSSize {
        switch self {
        case .cpu: return NSSize(width: 356, height: 470)
        case .ram: return NSSize(width: 346, height: 476)
        case .battery: return NSSize(width: 322, height: 244)
        case .weather: return NSSize(width: 340, height: 412)
        case .volume: return NSSize(width: 326, height: 322)
        case .media: return NSSize(width: 332, height: 214)
        case .keyboard: return NSSize(width: 316, height: 204)
        case .theme: return NSSize(width: 368, height: 460)
        case .opacity: return NSSize(width: 332, height: 420)
        }
    }

    var title: String {
        switch self {
        case .cpu: return "CPU & SoC"
        case .ram: return "Memory (RAM)"
        case .battery: return "Battery & Power"
        case .weather: return "Weather Forecast"
        case .volume: return "Audio & Output"
        case .media: return "Now Playing"
        case .keyboard: return "Input Source"
        case .theme: return "Color Theme"
        case .opacity: return "Window Opacity"
        }
    }

    var iconSymbol: String {
        switch self {
        case .cpu: return "cpu"
        case .ram: return "memorychip"
        case .battery: return "battery.75percent"
        case .weather: return "cloud.sun.fill"
        case .volume: return "speaker.wave.2.fill"
        case .media: return "music.note"
        case .keyboard: return "keyboard"
        case .theme: return "paintpalette.fill"
        case .opacity: return "square.on.square"
        }
    }
}

final class BarPopupView: NSView {
    private let mode: BarPopupMode
    private let theme = BarTheme.load()

    private let effectView = NSVisualEffectView()
    private let overlayView = NSView()
    private let tintLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    private let hdrIcon = NSImageView()
    private let hdrTitle = NSTextField(labelWithString: "")
    private let hdrBadge = NSTextField(labelWithString: "")
    private let hdrBadgeWrap = NSView()
    private let hdrActionBtn: BarPillButton
    private var hdrBadgeToActionConstraint: NSLayoutConstraint!
    private var hdrBadgeToEdgeConstraint: NSLayoutConstraint!

    private let bodyStack = NSStackView()
    private let scrollView = NSScrollView()
    private let scrollDoc = FlippedView()
    private let scrollStack = NSStackView()
    private let footerStack = NSStackView()

    private var selectableRows: [ItemPillRow] = []
    private var rowActions: [() -> Void] = []
    private var selectedIdx = 0
    private var refreshTimer: Timer?

    var onRequestClose: (() -> Void)?

    init(frame: NSRect, mode: BarPopupMode) {
        self.mode = mode
        self.hdrActionBtn = BarPillButton(theme: theme, symbol: "arrow.clockwise", title: "", radius: 7, compact: true)
        super.init(frame: frame)
        wantsLayer = true
        setupShell()
        loadContent()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        stopTimers()
    }

    func stopTimers() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func setupShell() {
        let radius: CGFloat = 14
        layer?.cornerRadius = radius
        layer?.masksToBounds = true

        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = radius
        effectView.layer?.masksToBounds = true
        addSubview(effectView)

        overlayView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.wantsLayer = true
        overlayView.layer?.cornerRadius = radius
        overlayView.layer?.masksToBounds = true
        addSubview(overlayView)

        tintLayer.backgroundColor = theme.islandBg.withAlphaComponent(0.90).cgColor
        tintLayer.cornerRadius = radius
        overlayView.layer?.addSublayer(tintLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = theme.accent.withAlphaComponent(0.38).cgColor
        borderLayer.lineWidth = 1.0
        overlayView.layer?.addSublayer(borderLayer)

        hdrIcon.translatesAutoresizingMaskIntoConstraints = false
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        hdrIcon.image = NSImage(systemSymbolName: mode.iconSymbol, accessibilityDescription: mode.title)?.withSymbolConfiguration(cfg)
        hdrIcon.contentTintColor = theme.accent
        addSubview(hdrIcon)

        hdrTitle.translatesAutoresizingMaskIntoConstraints = false
        hdrTitle.font = BarTheme.monoFont(size: 12.5, weight: .bold)
        hdrTitle.textColor = theme.textPrimary
        hdrTitle.stringValue = mode.title
        addSubview(hdrTitle)

        hdrBadgeWrap.translatesAutoresizingMaskIntoConstraints = false
        hdrBadgeWrap.wantsLayer = true
        hdrBadgeWrap.layer?.cornerRadius = 6
        hdrBadgeWrap.layer?.backgroundColor = theme.accent.withAlphaComponent(0.18).cgColor
        hdrBadgeWrap.setContentHuggingPriority(.required, for: .horizontal)
        hdrBadgeWrap.isHidden = true
        addSubview(hdrBadgeWrap)

        hdrBadge.translatesAutoresizingMaskIntoConstraints = false
        hdrBadge.font = BarTheme.monoFont(size: 10.0, weight: .bold)
        hdrBadge.textColor = theme.accentLight
        hdrBadge.alignment = .center
        hdrBadge.maximumNumberOfLines = 1
        hdrBadge.usesSingleLineMode = false
        hdrBadge.setContentHuggingPriority(.required, for: .horizontal)
        hdrBadgeWrap.addSubview(hdrBadge)

        hdrActionBtn.isHidden = true
        addSubview(hdrActionBtn)

        let divider = NSView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = theme.accent.withAlphaComponent(0.20).cgColor
        addSubview(divider)

        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 8
        addSubview(bodyStack)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        addSubview(scrollView)

        scrollDoc.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = scrollDoc

        scrollStack.translatesAutoresizingMaskIntoConstraints = false
        scrollStack.orientation = .vertical
        scrollStack.alignment = .leading
        scrollStack.spacing = 5
        scrollDoc.addSubview(scrollStack)

        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerStack.orientation = .horizontal
        footerStack.distribution = .fillEqually
        footerStack.spacing = 6
        addSubview(footerStack)

        hdrBadgeToActionConstraint = hdrBadgeWrap.trailingAnchor.constraint(equalTo: hdrActionBtn.leadingAnchor, constant: -6)
        hdrBadgeToEdgeConstraint = hdrBadgeWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: bottomAnchor),

            hdrIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            hdrIcon.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            hdrIcon.widthAnchor.constraint(equalToConstant: 16),
            hdrIcon.heightAnchor.constraint(equalToConstant: 16),

            hdrTitle.leadingAnchor.constraint(equalTo: hdrIcon.trailingAnchor, constant: 8),
            hdrTitle.centerYAnchor.constraint(equalTo: hdrIcon.centerYAnchor),

            hdrActionBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            hdrActionBtn.centerYAnchor.constraint(equalTo: hdrIcon.centerYAnchor),

            hdrBadgeWrap.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
            hdrBadgeToEdgeConstraint,
            hdrBadgeWrap.centerYAnchor.constraint(equalTo: hdrIcon.centerYAnchor),
            hdrBadge.leadingAnchor.constraint(equalTo: hdrBadgeWrap.leadingAnchor, constant: 7),
            hdrBadge.trailingAnchor.constraint(equalTo: hdrBadgeWrap.trailingAnchor, constant: -7),
            hdrBadge.centerYAnchor.constraint(equalTo: hdrBadgeWrap.centerYAnchor),
            hdrBadge.topAnchor.constraint(greaterThanOrEqualTo: hdrBadgeWrap.topAnchor, constant: 2),
            hdrBadge.bottomAnchor.constraint(lessThanOrEqualTo: hdrBadgeWrap.bottomAnchor, constant: -2),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            divider.topAnchor.constraint(equalTo: hdrIcon.bottomAnchor, constant: 10),
            divider.heightAnchor.constraint(equalToConstant: 1),

            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            bodyStack.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 10),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: bodyStack.bottomAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: footerStack.topAnchor, constant: -10),

            scrollDoc.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            scrollStack.leadingAnchor.constraint(equalTo: scrollDoc.leadingAnchor),
            scrollStack.trailingAnchor.constraint(equalTo: scrollDoc.trailingAnchor),
            scrollStack.topAnchor.constraint(equalTo: scrollDoc.topAnchor),
            scrollStack.bottomAnchor.constraint(equalTo: scrollDoc.bottomAnchor, constant: -2),

            footerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            footerStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    override func layout() {
        super.layout()
        tintLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    private func setBadge(_ text: String?) {
        if let t = text, !t.isEmpty {
            hdrBadge.stringValue = t
            hdrBadgeWrap.isHidden = false
        } else {
            hdrBadgeWrap.isHidden = true
        }
    }

    private func clearAll() {
        for v in bodyStack.arrangedSubviews { bodyStack.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in scrollStack.arrangedSubviews { scrollStack.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in footerStack.arrangedSubviews { footerStack.removeArrangedSubview(v); v.removeFromSuperview() }
        selectableRows.removeAll()
        rowActions.removeAll()
        selectedIdx = 0
    }

    private func addGridRow(_ views: [NSView]) {
        let row = NSStackView(views: views)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 6
        bodyStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
    }

    private func addFullBodyView(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
    }

    private func addSectionLabel(_ text: String, into target: NSStackView) {
        let lbl = NSTextField(labelWithString: text)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.font = BarTheme.monoFont(size: 10.0, weight: .bold)
        lbl.textColor = theme.textMuted
        target.addArrangedSubview(lbl)
    }

    private func addSelectableRow(
        symbol: String,
        title: String,
        subtitle: String,
        badge: String? = nil,
        rightSymbol: String? = nil,
        active: Bool = false,
        tint: NSColor? = nil,
        action: @escaping () -> Void
    ) {
        let idx = selectableRows.count
        let row = ItemPillRow(theme: theme)
        row.configure(symbol: symbol, title: title, subtitle: subtitle, badge: badge, rightSymbol: rightSymbol, active: active, tint: tint)
        row.onHover = { [weak self] in
            self?.selectIndex(idx)
        }
        row.onClick = { [weak self] in
            self?.selectIndex(idx)
            action()
        }
        selectableRows.append(row)
        rowActions.append(action)
        scrollStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: scrollStack.widthAnchor).isActive = true
    }

    private func addFooterButton(symbol: String, title: String, action: @escaping () -> Void) {
        let btn = BarPillButton(theme: theme, symbol: symbol, title: title, radius: 9, compact: false)
        btn.onClick = action
        footerStack.addArrangedSubview(btn)
    }

    private func loadContent() {
        switch mode {
        case .cpu: buildCPU(initial: true)
        case .ram: buildRAM(initial: true)
        case .battery: buildBattery()
        case .weather: buildWeather()
        case .volume: buildVolume()
        case .media: buildMedia()
        case .keyboard: buildKeyboard()
        case .theme: buildTheme()
        case .opacity: buildOpacity()
        }
    }

    // MARK: - 1. CPU & SoC

    private func buildCPU(initial: Bool) {
        let snap = SystemMonitorService.fetchCPUSnapshot()
        clearAll()
        let loadCol = snap.totalPct > 80 ? theme.red : (snap.totalPct > 60 ? theme.orange : theme.accentLight)
        setBadge(String(format: "%.0f%%", snap.totalPct))

        let c1 = MetricChipView(theme: theme, title: "CPU TEMP", value: snap.cpuTemp.map { "\($0)°C" } ?? "--°C", valueColor: theme.accentLight)
        let c2 = MetricChipView(theme: theme, title: "GPU TEMP", value: snap.gpuTemp.map { "\($0)°C" } ?? "--°C", valueColor: theme.blue)
        let c3 = MetricChipView(theme: theme, title: "SOC POWER", value: snap.sysPowerW.map { String(format: "%.1f W", $0) } ?? "-- W", valueColor: theme.green)
        addGridRow([c1, c2, c3])

        let loadChip = MetricChipView(theme: theme, title: "LOAD AVERAGE (1m · 5m)", value: snap.loadAvg, valueColor: loadCol)
        addFullBodyView(loadChip)

        addSectionLabel("APPLE SILICON CORES", into: scrollStack)
        let eCores = snap.cores.filter { $0.label.hasPrefix("E") }
        let pCores = snap.cores.filter { $0.label.hasPrefix("P") }
        let rowCount = max(eCores.count, pCores.count)
        if rowCount > 0 && !eCores.isEmpty && !pCores.isEmpty {
            for r in 0..<rowCount {
                let rowPair = NSStackView()
                rowPair.translatesAutoresizingMaskIntoConstraints = false
                rowPair.orientation = .horizontal
                rowPair.distribution = .fillEqually
                rowPair.spacing = 6

                let makeCell: (CoreTelemetry?) -> NSView = { c in
                    guard let c = c else { return NSView() }
                    let m = MeterBarRow(theme: self.theme, labelWidth: 22)
                    let pct = Int(c.usagePct.rounded())
                    let col = pct > 80 ? self.theme.red : (pct > 55 ? self.theme.orange : (c.label.hasPrefix("P") ? self.theme.accent : self.theme.blue))
                    m.configure(left: c.label, right: "\(pct)%", fraction: c.usagePct / 100.0, color: col)
                    return m
                }
                rowPair.addArrangedSubview(makeCell(r < eCores.count ? eCores[r] : nil))
                rowPair.addArrangedSubview(makeCell(r < pCores.count ? pCores[r] : nil))
                scrollStack.addArrangedSubview(rowPair)
                rowPair.widthAnchor.constraint(equalTo: scrollStack.widthAnchor).isActive = true
            }
        } else {
            for core in snap.cores {
                let m = MeterBarRow(theme: theme, labelWidth: 28)
                let pct = Int(core.usagePct.rounded())
                let col = pct > 80 ? theme.red : (pct > 55 ? theme.orange : (core.label.hasPrefix("P") ? theme.accent : theme.blue))
                let right = core.freqMhz.map { "\(pct)% · \($0)" } ?? "\(pct)%"
                m.configure(left: core.label, right: right, fraction: core.usagePct / 100.0, color: col)
                scrollStack.addArrangedSubview(m)
                m.widthAnchor.constraint(equalTo: scrollStack.widthAnchor).isActive = true
            }
        }

        if !snap.topProcs.isEmpty {
            addSectionLabel("TOP PROCESSES", into: scrollStack)
            for p in snap.topProcs {
                let row = MeterBarRow(theme: theme, labelWidth: 96)
                let num = Double(p.valueText.replacingOccurrences(of: "%", with: "")) ?? 0
                let displayName = p.name.count > 13 ? String(p.name.prefix(12)) + "…" : p.name
                row.configure(left: displayName, right: p.valueText, fraction: min(1.0, num / 100.0), color: theme.accent)
                scrollStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: scrollStack.widthAnchor).isActive = true
            }
        }

        addFooterButton(symbol: "terminal.fill", title: "Open btop") { [weak self] in
            CmdRunner.spawnDetached("/usr/bin/open", ["-na", "kitty", "--args", "-e", "btop"])
            self?.onRequestClose?()
        }
        addFooterButton(symbol: "waveform.path.ecg", title: "Activity Monitor") { [weak self] in
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"), configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            self?.onRequestClose?()
        }

        if initial {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.buildCPU(initial: false)
            }
        }
    }

    // MARK: - 2. RAM

    private func buildRAM(initial: Bool) {
        let snap = SystemMonitorService.fetchRAMSnapshot()
        clearAll()
        let col = snap.pressurePct > 85 ? theme.red : (snap.pressurePct > 70 ? theme.orange : theme.green)
        setBadge("\(snap.pressurePct)%")

        let mainMeter = MeterBarRow(theme: theme, labelWidth: 52)
        mainMeter.configure(
            left: "RAM",
            right: String(format: "%.1f/%.0f GB", snap.usedGB, snap.totalGB),
            fraction: snap.totalGB > 0 ? (snap.usedGB / snap.totalGB) : 0,
            color: col
        )
        addFullBodyView(mainMeter)

        addGridRow([
            MetricChipView(theme: theme, title: "ACTIVE", value: String(format: "%.2f GB", snap.activeGB), valueColor: theme.accentLight),
            MetricChipView(theme: theme, title: "WIRED", value: String(format: "%.2f GB", snap.wiredGB), valueColor: theme.blue),
            MetricChipView(theme: theme, title: "COMPRESSED", value: String(format: "%.2f GB", snap.compressedGB), valueColor: theme.orange)
        ])

        addGridRow([
            MetricChipView(theme: theme, title: "AVAILABLE", value: String(format: "%.2f GB", snap.freeGB), valueColor: theme.green),
            MetricChipView(theme: theme, title: "SWAP USED", value: String(format: "%.2f GB", snap.swapUsedGB), valueColor: theme.textPrimary)
        ])

        addSectionLabel("TOP MEMORY CONSUMERS", into: scrollStack)
        for p in snap.topProcs {
            addSelectableRow(
                symbol: "square.stack.3d.up.fill",
                title: p.name,
                subtitle: "Resident memory",
                badge: p.valueText,
                rightSymbol: nil
            ) {}
        }

        addFooterButton(symbol: "terminal.fill", title: "Open btop") { [weak self] in
            CmdRunner.spawnDetached("/usr/bin/open", ["-na", "kitty", "--args", "-e", "btop"])
            self?.onRequestClose?()
        }
        addFooterButton(symbol: "waveform.path.ecg", title: "Activity Monitor") { [weak self] in
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"), configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            self?.onRequestClose?()
        }

        if initial {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                self?.buildRAM(initial: false)
            }
        }
    }

    // MARK: - 3. Battery

    private func buildBattery() {
        let snap = BatteryService.fetch()
        clearAll()
        let tint = snap.isCharging ? theme.green : (snap.chargePct <= 20 ? theme.red : theme.accent)
        setBadge("\(snap.chargePct)%")

        let bar = MeterBarRow(theme: theme, labelWidth: 64)
        bar.configure(
            left: snap.isAC ? (snap.isCharging ? "Charging" : "AC Power") : "Battery",
            right: snap.timeRemaining,
            fraction: Double(snap.chargePct) / 100.0,
            color: tint
        )
        addFullBodyView(bar)

        addGridRow([
            MetricChipView(theme: theme, title: "HEALTH", value: "\(snap.healthPct)%", valueColor: snap.healthPct >= 80 ? theme.green : theme.orange),
            MetricChipView(theme: theme, title: "CYCLES", value: "\(snap.cycles)", valueColor: theme.accentLight),
            MetricChipView(theme: theme, title: "TEMP", value: String(format: "%.1f°C", snap.tempC), valueColor: theme.blue)
        ])

        addGridRow([
            MetricChipView(theme: theme, title: "POWER DRAW", value: String(format: "%.1f W", snap.watts), valueColor: theme.textPrimary),
            MetricChipView(theme: theme, title: "LOW POWER", value: snap.lowPowerMode ? "Enabled" : "Off", valueColor: snap.lowPowerMode ? theme.orange : theme.textMuted)
        ])

        addFooterButton(symbol: "battery.100percent.bolt", title: "Battery Settings ↗") { [weak self] in
            if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            self?.onRequestClose?()
        }
    }

    // MARK: - 4. Weather

    private func buildWeather() {
        clearAll()
        hdrActionBtn.isHidden = false
        hdrBadgeToEdgeConstraint.isActive = false
        hdrBadgeToActionConstraint.isActive = true
        hdrActionBtn.update(symbol: "arrow.clockwise", title: "Refresh")
        hdrActionBtn.onClick = { [weak self] in
            self?.hdrActionBtn.update(title: "…")
            WeatherService.fetchLiveAsync { snap in
                self?.hdrActionBtn.update(title: "Refresh")
                if let s = snap { self?.renderWeather(s) }
            }
        }

        if let cached = WeatherService.loadCached() {
            renderWeather(cached)
            let age = Date().timeIntervalSince1970 - cached.updatedAt
            if age > 600 {
                WeatherService.fetchLiveAsync { [weak self] fresh in
                    if let s = fresh { self?.renderWeather(s) }
                }
            }
        } else {
            setBadge("…")
            let loading = MetricChipView(theme: theme, title: "WEATHER", value: "Loading wttr.in...", valueColor: theme.accentLight)
            addFullBodyView(loading)
            WeatherService.fetchLiveAsync { [weak self] fresh in
                if let s = fresh { self?.renderWeather(s) }
            }
        }
    }

    private func renderWeather(_ w: WeatherSnapshot) {
        clearAll()
        let tempNum = Int(w.tempC) ?? 0
        let tempSigned = tempNum > 0 ? "+\(tempNum)°C" : "\(w.tempC)°C"
        let feelsNum = Int(w.feelsC) ?? 0
        let feelsSigned = feelsNum > 0 ? "+\(feelsNum)°C" : "\(w.feelsC)°C"
        setBadge(tempSigned)

        let hero = ItemPillRow(theme: theme)
        hero.configure(
            symbol: WeatherService.symbol(for: w.code),
            title: w.city,
            subtitle: "\(w.desc) · Feels like \(feelsSigned)",
            badge: tempSigned,
            rightSymbol: nil,
            active: true,
            tint: theme.accent
        )
        addFullBodyView(hero)

        addGridRow([
            MetricChipView(theme: theme, title: "WIND", value: "\(w.windKmph) km/h", valueColor: theme.green),
            MetricChipView(theme: theme, title: "HUMIDITY", value: "\(w.humidity)%", valueColor: theme.blue),
            MetricChipView(theme: theme, title: "PRESSURE", value: "\(w.pressureMb) hPa", valueColor: theme.accentLight)
        ])

        addSectionLabel("FORECAST", into: scrollStack)
        for (i, d) in w.forecast.enumerated() {
            let label: String
            switch i {
            case 0: label = "Today"
            case 1: label = "Tomorrow"
            default: label = d.date
            }
            let avgNum = Int(d.avgC) ?? 0
            let avgSigned = avgNum > 0 ? "+\(avgNum)°C" : "\(d.avgC)°C"
            addSelectableRow(
                symbol: "calendar",
                title: label,
                subtitle: "Low \(d.minC)°C · High \(d.maxC)°C",
                badge: avgSigned,
                rightSymbol: nil
            ) {}
        }

        addFooterButton(symbol: "dot.radiowaves.left.and.right", title: "Weather Radar ↗") { [weak self] in
            CmdRunner.spawnDetached("/usr/bin/open", ["-na", "kitty", "--args", "-e", "/opt/homebrew/bin/linecast", "radar"])
            self?.onRequestClose?()
        }
    }

    // MARK: - 5. Volume & Audio Outputs

    private func buildVolume() {
        let st = AudioService.readState()
        let devices = AudioService.listDevices()
        clearAll()
        setBadge(st.muted ? "MUTE" : "\(st.volume)%")

        let slider = BarSliderControl(theme: theme)
        slider.value = st.muted ? 0 : st.volume
        slider.onChange = { [weak self] val, _ in
            self?.setBadge(val == 0 ? "MUTE" : "\(val)%")
            AudioService.setVolume(val)
        }
        addFullBodyView(slider)

        let muteBtn = BarPillButton(
            theme: theme,
            symbol: st.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
            title: st.muted ? "Unmute" : "Mute",
            radius: 9,
            compact: true
        )
        muteBtn.isToggledOn = st.muted
        muteBtn.accentTint = st.muted ? theme.red : theme.accent
        muteBtn.onClick = { [weak self] in
            AudioService.toggleMute {
                self?.buildVolume()
            }
        }

        let minusBtn = BarPillButton(theme: theme, symbol: "minus", title: "-5%", radius: 9, compact: true)
        minusBtn.onClick = { [weak self, weak slider] in
            guard let slider = slider else { return }
            let next = max(0, slider.value - 5)
            slider.value = next
            AudioService.setVolume(next)
            self?.setBadge(next == 0 ? "MUTE" : "\(next)%")
        }

        let plusBtn = BarPillButton(theme: theme, symbol: "plus", title: "+5%", radius: 9, compact: true)
        plusBtn.onClick = { [weak self, weak slider] in
            guard let slider = slider else { return }
            let next = min(100, slider.value + 5)
            slider.value = next
            AudioService.setVolume(next)
            self?.setBadge("\(next)%")
        }

        addGridRow([minusBtn, muteBtn, plusBtn])
        addSectionLabel("OUTPUT DEVICES", into: scrollStack)

        for dev in devices {
            let sym = dev.name.localizedCaseInsensitiveContains("Head") || dev.name.localizedCaseInsensitiveContains("AirPods")
                ? "headphones"
                : "hifispeaker.fill"
            addSelectableRow(
                symbol: sym,
                title: dev.name,
                subtitle: dev.isCurrent ? "Active audio output" : "Click or press Enter to switch",
                badge: dev.isCurrent ? "ACTIVE" : nil,
                rightSymbol: dev.isCurrent ? "checkmark.circle.fill" : "arrow.right",
                active: dev.isCurrent,
                tint: dev.isCurrent ? theme.green : nil
            ) { [weak self] in
                AudioService.selectDevice(uid: dev.uid) {
                    self?.buildVolume()
                }
            }
        }

        addFooterButton(symbol: "slider.horizontal.3", title: "Sound Settings ↗") { [weak self] in
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            self?.onRequestClose?()
        }
        refreshSelection()
    }

    // MARK: - 6. Media

    private func buildMedia() {
        let st = MediaService.fetch()
        clearAll()
        setBadge(st.isPlaying ? "PLAY" : "IDLE")

        let isIdle = !st.isPlaying && st.title == "Nothing Playing"
        let card = ItemPillRow(theme: theme)
        card.configure(
            symbol: st.isPlaying ? "music.note" : "music.quarternote.3",
            title: st.title,
            subtitle: isIdle ? st.artist : "\(st.artist) · \(st.app)",
            badge: isIdle ? nil : st.app.uppercased(),
            rightSymbol: nil,
            active: st.isPlaying,
            tint: theme.accent
        )
        addFullBodyView(card)

        let prev = BarPillButton(theme: theme, symbol: "backward.fill", title: "Prev", radius: 9, compact: true)
        prev.onClick = { [weak self] in
            MediaService.send("previous")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.buildMedia() }
        }
        let play = BarPillButton(theme: theme, symbol: st.isPlaying ? "pause.fill" : "play.fill", title: st.isPlaying ? "Pause" : "Play", radius: 9, compact: true)
        play.isToggledOn = true
        play.onClick = { [weak self] in
            MediaService.send("togglePlayPause")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.buildMedia() }
        }
        let next = BarPillButton(theme: theme, symbol: "forward.fill", title: "Next", radius: 9, compact: true)
        next.onClick = { [weak self] in
            MediaService.send("next")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.buildMedia() }
        }
        addGridRow([prev, play, next])

        addFooterButton(symbol: "paperplane.fill", title: "Telegram Music") { [weak self] in
            CmdRunner.spawnDetached(NSHomeDirectory() + "/.local/bin/tg_music", ["--toggle"])
            self?.onRequestClose?()
        }
    }

    // MARK: - 7. Keyboard Layout

    private func buildKeyboard() {
        clearAll()
        let kbdBin = NSHomeDirectory() + "/.config/sketchybar/helpers/event_providers/keyboard_load/bin/keyboard_load"
        let current = CmdRunner.run(kbdBin, ["current"], timeout: 1.0).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        setBadge(current.isEmpty ? "KBD" : current)

        addSectionLabel("INPUT LAYOUTS", into: scrollStack)
        addSelectableRow(
            symbol: "globe",
            title: "Switch Layout (EN ↔ RU)",
            subtitle: "Current active source: \(current.isEmpty ? "Unknown" : current)",
            badge: current.isEmpty ? nil : current,
            rightSymbol: "arrow.triangle.2.circlepath",
            active: true,
            tint: theme.accent
        ) { [weak self] in
            _ = CmdRunner.run(kbdBin, ["toggle"], timeout: 1.0)
            self?.buildKeyboard()
        }

        addFooterButton(symbol: "keyboard", title: "Keyboard Settings ↗") { [weak self] in
            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            self?.onRequestClose?()
        }
        refreshSelection()
    }

    // MARK: - 8. Theme Switcher

    private func buildTheme() {
        clearAll()
        let info = ThemeService.list()
        setBadge(info.mode == "wallpaper" ? "AUTO" : "PRESET")
        addSectionLabel("PALETTES", into: scrollStack)

        addSelectableRow(
            symbol: "photo.on.rectangle.angled",
            title: "Auto · Wallpaper Palette",
            subtitle: "Sync palette with wallpaper",
            badge: info.mode == "wallpaper" ? "ACTIVE" : nil,
            rightSymbol: info.mode == "wallpaper" ? "checkmark.circle.fill" : "arrow.right",
            active: info.mode == "wallpaper",
            tint: theme.accent
        ) { [weak self] in
            ThemeService.apply(args: ["--auto"]) { self?.onRequestClose?() }
        }

        if info.mode == "preset" {
            addSelectableRow(
                symbol: info.locked ? "lock.fill" : "lock.open",
                title: info.locked ? "Unlock Preset" : "Lock Preset",
                subtitle: info.locked ? "Allow wallpaper updates to overwrite theme" : "Prevent wallpaper updates from switching theme",
                badge: info.locked ? "LOCKED" : nil,
                rightSymbol: "arrow.right"
            ) { [weak self] in
                ThemeService.apply(args: [info.locked ? "--unlock" : "--lock"]) { self?.buildTheme() }
            }
        }

        for p in info.presets {
            let tint = NSColor(hex: p.accentHex) ?? theme.accent
            addSelectableRow(
                symbol: "paintpalette.fill",
                title: p.name,
                subtitle: "\(p.appearance) · \(p.accentHex)",
                badge: p.isActive ? (p.isLocked ? "LOCKED" : "ACTIVE") : nil,
                rightSymbol: p.isActive ? "checkmark.circle.fill" : "arrow.right",
                active: p.isActive,
                tint: tint
            ) { [weak self] in
                ThemeService.apply(args: ["--preset", p.id]) { self?.onRequestClose?() }
            }
        }

        addFooterButton(symbol: "paperplane.fill", title: "Telegram Palette") { [weak self] in
            let pal = NSHomeDirectory() + "/.config/theme/Kitty.palette"
            if FileManager.default.fileExists(atPath: pal) {
                NSWorkspace.shared.open(URL(fileURLWithPath: pal))
            }
            self?.onRequestClose?()
        }
        refreshSelection()
    }

    // MARK: - 9. Window Opacity

    private func buildOpacity() {
        let info = OpacityService.focusedWindowInfo()
        clearAll()
        setBadge("\(info.pct)%")
        addSectionLabel("TARGET: \(info.app.uppercased())", into: scrollStack)

        let steps = [1.00, 0.90, 0.85, 0.80, 0.75, 0.70, 0.60, 0.50, 0.35]
        for v in steps {
            let pct = Int((v * 100.0).rounded())
            let cur = abs(pct - info.pct) <= 2
            addSelectableRow(
                symbol: pct == 100 ? "square.fill" : "square.lefthalf.filled",
                title: "\(pct)% Opacity",
                subtitle: pct == 100 ? "Fully opaque window" : "Translucent glass effect",
                badge: cur ? "CURRENT" : nil,
                rightSymbol: cur ? "checkmark.circle.fill" : "arrow.right",
                active: cur,
                tint: theme.accent
            ) { [weak self] in
                _ = OpacityService.setOpacity(v, windowId: info.id)
                self?.onRequestClose?()
            }
        }

        addFooterButton(symbol: "circle.lefthalf.filled", title: "Focus Dim") { [weak self] in
            OpacityService.setFocusDim()
            self?.onRequestClose?()
        }
        addFooterButton(symbol: "arrow.counterclockwise", title: "Reset Rules") { [weak self] in
            OpacityService.resetRules(windowId: info.id)
            self?.onRequestClose?()
        }
        refreshSelection()
    }

    // MARK: - Selection & Keyboard

    private func selectIndex(_ idx: Int) {
        guard idx >= 0 && idx < selectableRows.count && idx != selectedIdx else { return }
        selectedIdx = idx
        refreshSelection()
    }

    private func refreshSelection() {
        for (i, r) in selectableRows.enumerated() {
            r.isSelected = (i == selectedIdx)
        }
        if selectedIdx >= 0 && selectedIdx < selectableRows.count {
            let target = selectableRows[selectedIdx]
            if !scrollView.documentVisibleRect.contains(target.frame) {
                target.scrollToVisible(target.bounds)
            }
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onRequestClose?()
        case 126: // Up
            if !selectableRows.isEmpty {
                selectedIdx = (selectedIdx - 1 + selectableRows.count) % selectableRows.count
                refreshSelection()
            }
        case 125: // Down
            if !selectableRows.isEmpty {
                selectedIdx = (selectedIdx + 1) % selectableRows.count
                refreshSelection()
            }
        case 36, 76: // Enter
            if selectedIdx >= 0 && selectedIdx < rowActions.count {
                rowActions[selectedIdx]()
            }
        default:
            if (event.charactersIgnoringModifiers ?? "").lowercased() == "q" {
                onRequestClose?()
            } else {
                super.keyDown(with: event)
            }
        }
    }
}
