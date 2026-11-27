import AppKit
import QuartzCore

enum HubTab: Int, CaseIterable {
    case wifi = 0
    case bluetooth = 1
    case airdrop = 2
}

final class ControlHubView: NSView, NSTextFieldDelegate {
    private var theme = BarTheme.load()
    private let wifiService = WiFiService()
    private let btService = BluetoothService()
    private let airDropService = AirDropService()

    private let effectView = NSVisualEffectView()
    private let overlayView = NSView()
    private let tintLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    // Top bar pills (Wi-Fi / Bluetooth / AirDrop)
    private let wifiTabBtn: BarPillButton
    private let btTabBtn: BarPillButton
    private let adTabBtn: BarPillButton

    // Telemetry micro-strip matching bar info pills
    private let telemetryWrap = NSView()
    private let pingChip = NSTextField(labelWithString: "-- ms")
    private let bandChip = NSTextField(labelWithString: "Wi-Fi")
    private let ipChip = NSTextField(labelWithString: "--")
    private let vpnChip = NSTextField(labelWithString: "VPN Off")

    // Section action bar (Title + Refresh + Power Pill)
    private let sectionTitle = NSTextField(labelWithString: "Wi-Fi Networks")
    private let refreshBtn: BarPillButton
    private let powerBtn: BarPillButton

    // Search filter pill (Wi-Fi / Bluetooth)
    private let searchWrap = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()

    // Inline password entry bar (replaces external AppleScript dialog)
    private let passwordWrap = NSView()
    private let passwordPromptLabel = NSTextField(labelWithString: "Password")
    private let passwordFieldWrap = NSView()
    private let passwordField = NSSecureTextField()
    private let passwordConnectBtn: BarPillButton
    private let passwordCancelBtn: BarPillButton

    // Switchable top constraints for scrollView (Search / Password / AirDrop)
    private var scrollTopToSearchConstraint: NSLayoutConstraint!
    private var scrollTopToPasswordConstraint: NSLayoutConstraint!
    private var scrollTopToSectionConstraint: NSLayoutConstraint!

    // Scroll list
    private let scrollView = NSScrollView()
    private let listDoc = FlippedView()
    private let listStack = NSStackView()
    private var listRowViews: [ItemPillRow] = []

    // Status toast / error footer + action pill (e.g. "Settings ↗")
    private let statusLabel = NSTextField(labelWithString: "")
    private let settingsActionBtn: BarPillButton
    private let footerHintLabel = NSTextField(labelWithString: "↑↓ Select · ⏎ Connect · Tab Switch · Esc Close")

    // State
    private var activeTab: HubTab = .wifi
    private var telemetry = NetTelemetry()
    private var allWiFi: [WiFiNetworkInfo] = []
    private var filteredWiFi: [WiFiNetworkInfo] = []
    private var btPowerOn = false
    private var allBT: [BTDeviceInfo] = []
    private var filteredBT: [BTDeviceInfo] = []
    private var airDropMode: AirDropMode = .contactsOnly
    private var selectedIndex: Int = 0
    private var lastKeyboardMouseLocation: NSPoint?
    private var isScanningWiFi = false
    private var scanGeneration = 0
    private var connectGeneration = 0
    private var isConnecting = false
    private var pendingPasswordNetwork: WiFiNetworkInfo?
    private var statusActionURL: String?

    var onRequestClose: (() -> Void)?

    init(frame: NSRect, initialTab: HubTab = .wifi) {
        self.activeTab = initialTab
        self.wifiTabBtn = BarPillButton(theme: theme, symbol: "wifi", title: "Wi-Fi", radius: 10, compact: false)
        self.btTabBtn = BarPillButton(theme: theme, symbol: "wave.3.right", title: "BT", radius: 10, compact: false)
        self.adTabBtn = BarPillButton(theme: theme, symbol: "airplayaudio", title: "AirDrop", radius: 10, compact: false)
        self.refreshBtn = BarPillButton(theme: theme, symbol: "arrow.clockwise", title: "", radius: 8, compact: true)
        self.powerBtn = BarPillButton(theme: theme, symbol: "power", title: "ON", radius: 8, compact: true)
        self.passwordConnectBtn = BarPillButton(theme: theme, symbol: "checkmark", title: "Join", radius: 8, compact: true)
        self.passwordCancelBtn = BarPillButton(theme: theme, symbol: nil, title: "Cancel", radius: 8, compact: true)
        self.settingsActionBtn = BarPillButton(theme: theme, symbol: "arrow.up.right", title: "Settings", radius: 7, compact: true)

        super.init(frame: frame)
        wantsLayer = true
        setupUI()
        wireCallbacks()
        loadInitialData()
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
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

        // 1. Top 3 expanded-bar pill tabs
        let tabRow = NSStackView(views: [wifiTabBtn, btTabBtn, adTabBtn])
        tabRow.translatesAutoresizingMaskIntoConstraints = false
        tabRow.orientation = .horizontal
        tabRow.distribution = .fillEqually
        tabRow.spacing = 6
        addSubview(tabRow)

        // 2. Micro telemetry bar pill
        telemetryWrap.translatesAutoresizingMaskIntoConstraints = false
        telemetryWrap.wantsLayer = true
        telemetryWrap.layer?.cornerRadius = 8
        telemetryWrap.layer?.backgroundColor = theme.pillIdle.cgColor
        telemetryWrap.layer?.borderWidth = 1
        telemetryWrap.layer?.borderColor = theme.borderSubtle.cgColor
        addSubview(telemetryWrap)

        let dot1 = NSTextField(labelWithString: "•")
        let dot2 = NSTextField(labelWithString: "•")
        let dot3 = NSTextField(labelWithString: "•")
        for lbl in [pingChip, bandChip, ipChip, vpnChip] {
            lbl.font = BarTheme.monoFont(size: 10.0, weight: .semibold)
            lbl.maximumNumberOfLines = 1
            lbl.usesSingleLineMode = false
            lbl.textColor = theme.textMuted
            lbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        ipChip.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ipChip.lineBreakMode = .byTruncatingMiddle
        for sep in [dot1, dot2, dot3] {
            sep.font = BarTheme.monoFont(size: 9.0, weight: .regular)
            sep.textColor = theme.textMuted.withAlphaComponent(0.50)
            sep.maximumNumberOfLines = 1
            sep.usesSingleLineMode = false
            sep.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let telStack = NSStackView(views: [pingChip, dot1, bandChip, dot2, ipChip, dot3, vpnChip])
        telStack.translatesAutoresizingMaskIntoConstraints = false
        telStack.orientation = .horizontal
        telStack.distribution = .fill
        telStack.spacing = 8
        telStack.alignment = .centerY
        telemetryWrap.addSubview(telStack)

        // 3. Section header row (Title + Refresh + Power)
        sectionTitle.translatesAutoresizingMaskIntoConstraints = false
        sectionTitle.font = BarTheme.monoFont(size: 11.5, weight: .bold)
        sectionTitle.textColor = theme.textPrimary
        addSubview(sectionTitle)

        let hdrControls = NSStackView(views: [refreshBtn, powerBtn])
        hdrControls.translatesAutoresizingMaskIntoConstraints = false
        hdrControls.orientation = .horizontal
        hdrControls.spacing = 6
        addSubview(hdrControls)

        // 4. Filter search pill
        searchWrap.translatesAutoresizingMaskIntoConstraints = false
        searchWrap.wantsLayer = true
        searchWrap.layer?.cornerRadius = 10
        searchWrap.layer?.backgroundColor = theme.surfaceBg.withAlphaComponent(0.55).cgColor
        searchWrap.layer?.borderWidth = 1.0
        searchWrap.layer?.borderColor = theme.accent.withAlphaComponent(0.32).cgColor
        addSubview(searchWrap)

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        let searchCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?.withSymbolConfiguration(searchCfg)
        searchIcon.contentTintColor = theme.accent
        searchWrap.addSubview(searchIcon)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = BarTheme.monoFont(size: 12.0, weight: .medium)
        searchField.textColor = theme.textPrimary
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Filter networks...",
            attributes: [
                .foregroundColor: theme.textMuted,
                .font: BarTheme.monoFont(size: 11.5, weight: .regular)
            ]
        )
        searchField.delegate = self
        searchWrap.addSubview(searchField)

        // 5. Inline password entry card (hidden until needed)
        passwordWrap.translatesAutoresizingMaskIntoConstraints = false
        passwordWrap.wantsLayer = true
        passwordWrap.layer?.cornerRadius = 10
        passwordWrap.layer?.backgroundColor = theme.surfaceBg.withAlphaComponent(0.78).cgColor
        passwordWrap.layer?.borderWidth = 1.0
        passwordWrap.layer?.borderColor = theme.accent.withAlphaComponent(0.65).cgColor
        passwordWrap.isHidden = true
        addSubview(passwordWrap)

        passwordPromptLabel.translatesAutoresizingMaskIntoConstraints = false
        passwordPromptLabel.font = BarTheme.monoFont(size: 10.5, weight: .bold)
        passwordPromptLabel.textColor = theme.accentLight
        passwordPromptLabel.maximumNumberOfLines = 1
        passwordPromptLabel.usesSingleLineMode = false
        passwordPromptLabel.lineBreakMode = .byTruncatingTail
        passwordWrap.addSubview(passwordPromptLabel)

        passwordFieldWrap.translatesAutoresizingMaskIntoConstraints = false
        passwordFieldWrap.wantsLayer = true
        passwordFieldWrap.layer?.cornerRadius = 7
        passwordFieldWrap.layer?.backgroundColor = theme.islandBg.withAlphaComponent(0.90).cgColor
        passwordFieldWrap.layer?.borderWidth = 1.0
        passwordFieldWrap.layer?.borderColor = theme.borderSubtle.cgColor
        passwordWrap.addSubview(passwordFieldWrap)

        passwordField.translatesAutoresizingMaskIntoConstraints = false
        passwordField.isBezeled = false
        passwordField.isBordered = false
        passwordField.drawsBackground = false
        passwordField.focusRingType = .none
        passwordField.font = BarTheme.monoFont(size: 12.0, weight: .medium)
        passwordField.textColor = theme.textPrimary
        passwordField.delegate = self
        passwordFieldWrap.addSubview(passwordField)

        let pwBtnRow = NSStackView(views: [passwordCancelBtn, passwordConnectBtn])
        pwBtnRow.translatesAutoresizingMaskIntoConstraints = false
        pwBtnRow.orientation = .horizontal
        pwBtnRow.spacing = 6
        passwordWrap.addSubview(pwBtnRow)

        // 6. Scroll list
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        addSubview(scrollView)

        listDoc.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = listDoc

        listStack.translatesAutoresizingMaskIntoConstraints = false
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 5
        listDoc.addSubview(listStack)

        // 7. Footer status + hints
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = BarTheme.monoFont(size: 10.5, weight: .semibold)
        statusLabel.textColor = theme.accentLight
        statusLabel.maximumNumberOfLines = 1
        statusLabel.usesSingleLineMode = false
        statusLabel.lineBreakMode = .byTruncatingTail
        addSubview(statusLabel)

        settingsActionBtn.isHidden = true
        addSubview(settingsActionBtn)

        footerHintLabel.translatesAutoresizingMaskIntoConstraints = false
        footerHintLabel.font = BarTheme.monoFont(size: 9.5, weight: .regular)
        footerHintLabel.textColor = theme.textMuted.withAlphaComponent(0.75)
        footerHintLabel.alignment = .center
        addSubview(footerHintLabel)

        scrollTopToSearchConstraint = scrollView.topAnchor.constraint(equalTo: searchWrap.bottomAnchor, constant: 8)
        scrollTopToPasswordConstraint = scrollView.topAnchor.constraint(equalTo: passwordWrap.bottomAnchor, constant: 8)
        scrollTopToSectionConstraint = scrollView.topAnchor.constraint(equalTo: sectionTitle.bottomAnchor, constant: 10)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: bottomAnchor),

            tabRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            tabRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            tabRow.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            tabRow.heightAnchor.constraint(equalToConstant: 32),

            telemetryWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            telemetryWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            telemetryWrap.topAnchor.constraint(equalTo: tabRow.bottomAnchor, constant: 8),
            telemetryWrap.heightAnchor.constraint(equalToConstant: 26),

            telStack.centerXAnchor.constraint(equalTo: telemetryWrap.centerXAnchor),
            telStack.leadingAnchor.constraint(greaterThanOrEqualTo: telemetryWrap.leadingAnchor, constant: 10),
            telStack.trailingAnchor.constraint(lessThanOrEqualTo: telemetryWrap.trailingAnchor, constant: -10),
            telStack.centerYAnchor.constraint(equalTo: telemetryWrap.centerYAnchor),

            sectionTitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            sectionTitle.topAnchor.constraint(equalTo: telemetryWrap.bottomAnchor, constant: 10),

            hdrControls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            hdrControls.centerYAnchor.constraint(equalTo: sectionTitle.centerYAnchor),

            searchWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            searchWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            searchWrap.topAnchor.constraint(equalTo: sectionTitle.bottomAnchor, constant: 8),
            searchWrap.heightAnchor.constraint(equalToConstant: 32),

            searchIcon.leadingAnchor.constraint(equalTo: searchWrap.leadingAnchor, constant: 10),
            searchIcon.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 14),
            searchIcon.heightAnchor.constraint(equalToConstant: 14),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 7),
            searchField.trailingAnchor.constraint(equalTo: searchWrap.trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),

            passwordWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            passwordWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            passwordWrap.topAnchor.constraint(equalTo: sectionTitle.bottomAnchor, constant: 8),

            passwordPromptLabel.leadingAnchor.constraint(equalTo: passwordWrap.leadingAnchor, constant: 10),
            passwordPromptLabel.trailingAnchor.constraint(equalTo: passwordWrap.trailingAnchor, constant: -10),
            passwordPromptLabel.topAnchor.constraint(equalTo: passwordWrap.topAnchor, constant: 8),

            passwordFieldWrap.leadingAnchor.constraint(equalTo: passwordWrap.leadingAnchor, constant: 10),
            passwordFieldWrap.trailingAnchor.constraint(equalTo: passwordWrap.trailingAnchor, constant: -10),
            passwordFieldWrap.topAnchor.constraint(equalTo: passwordPromptLabel.bottomAnchor, constant: 6),
            passwordFieldWrap.heightAnchor.constraint(equalToConstant: 30),

            passwordField.leadingAnchor.constraint(equalTo: passwordFieldWrap.leadingAnchor, constant: 9),
            passwordField.trailingAnchor.constraint(equalTo: passwordFieldWrap.trailingAnchor, constant: -9),
            passwordField.centerYAnchor.constraint(equalTo: passwordFieldWrap.centerYAnchor),

            pwBtnRow.trailingAnchor.constraint(equalTo: passwordWrap.trailingAnchor, constant: -10),
            pwBtnRow.topAnchor.constraint(equalTo: passwordFieldWrap.bottomAnchor, constant: 8),
            pwBtnRow.bottomAnchor.constraint(equalTo: passwordWrap.bottomAnchor, constant: -8),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollTopToSearchConstraint,
            scrollView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),

            listDoc.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            listStack.leadingAnchor.constraint(equalTo: listDoc.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: listDoc.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: listDoc.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: listDoc.bottomAnchor, constant: -4),

            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: settingsActionBtn.leadingAnchor, constant: -8),
            statusLabel.bottomAnchor.constraint(equalTo: footerHintLabel.topAnchor, constant: -5),

            settingsActionBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            settingsActionBtn.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),

            footerHintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footerHintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            footerHintLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])
    }

    private func wireCallbacks() {
        wifiTabBtn.onClick = { [weak self] in self?.switchTab(.wifi) }
        btTabBtn.onClick = { [weak self] in self?.switchTab(.bluetooth) }
        adTabBtn.onClick = { [weak self] in self?.switchTab(.airdrop) }

        refreshBtn.onClick = { [weak self] in self?.triggerRefresh() }
        powerBtn.onClick = { [weak self] in self?.toggleActivePower() }

        passwordConnectBtn.onClick = { [weak self] in self?.submitInlinePassword() }
        passwordCancelBtn.onClick = { [weak self] in self?.hidePasswordPrompt() }
        settingsActionBtn.onClick = { [weak self] in self?.openActionSettings() }
    }

    override func layout() {
        super.layout()
        tintLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    func focusInitialField() {
        if passwordWrap.isHidden && activeTab != .airdrop {
            window?.makeFirstResponder(searchField)
        } else {
            window?.makeFirstResponder(self)
        }
    }

    // MARK: - Data Loading (Instant First Frame + Async Live Refresh)

    private func loadInitialData() {
        // Request CoreLocation quietly once if not yet determined so future Wi-Fi scans need zero subprocesses
        wifiService.requestLocationPermissionIfNeeded()

        let snap = wifiService.loadFastSnapshot()
        telemetry = snap.telemetry
        allWiFi = snap.networks
        airDropMode = airDropService.readMode()

        applyFilters()
        updateTelemetryUI()
        updateTabPills()
        updateHeaderButtons()
        if allWiFi.isEmpty && telemetry.powerOn {
            isScanningWiFi = true
        }
        rebuildListRows()

        // Background async tasks (0 UI stall)
        wifiService.fetchPingAsync { [weak self] ms in
            self?.telemetry.pingMs = ms
            self?.updateTelemetryUI()
        }
        triggerWiFiScan(silent: true)
        refreshBluetoothState()
    }

    private func triggerRefresh() {
        switch activeTab {
        case .wifi:
            triggerWiFiScan(silent: false)
        case .bluetooth:
            setStatus("Refreshing Bluetooth devices...", color: theme.accentLight)
            refreshBluetoothState()
        case .airdrop:
            airDropMode = airDropService.readMode()
            updateTabPills()
            rebuildListRows()
            setStatus("AirDrop: \(airDropMode.detailLabel)", color: theme.accentLight)
        }
    }

    private func triggerWiFiScan(silent: Bool) {
        scanGeneration += 1
        let gen = scanGeneration
        isScanningWiFi = true
        if !silent {
            setStatus("Scanning Wi-Fi networks...", color: theme.accentLight)
        }
        refreshBtn.update(title: silent ? "" : "…")
        wifiService.refreshScanAsync { [weak self] tel, nets in
            guard let self = self, gen == self.scanGeneration else { return }
            self.isScanningWiFi = false
            self.refreshBtn.update(title: "")
            let preservedPing = self.telemetry.pingMs
            self.telemetry = tel
            self.telemetry.pingMs = preservedPing
            self.allWiFi = nets
            self.applyFilters()
            self.updateTelemetryUI()
            self.updateTabPills()
            if self.activeTab == .wifi {
                self.rebuildListRows()
                if !silent {
                    self.setStatus("Found \(nets.filter(\.inRange).count) nearby networks", color: self.theme.green)
                }
            }
        }
    }

    private func refreshBluetoothState() {
        btService.fetchStateAsync { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let state):
                self.btPowerOn = state.powerOn
                self.allBT = state.devices
                self.applyFilters()
                self.updateTabPills()
                if self.activeTab == .bluetooth {
                    self.rebuildListRows()
                    self.updateHeaderButtons()
                }
            case .failure(let err):
                if self.activeTab == .bluetooth {
                    self.setStatus(err.localizedDescription, color: self.theme.orange)
                }
            }
        }
    }

    // MARK: - Tabs & UI Updates

    private func switchTab(_ tab: HubTab) {
        if activeTab == tab { return }
        hidePasswordPrompt()
        activeTab = tab
        searchField.stringValue = ""
        selectedIndex = 0
        settingsActionBtn.isHidden = true
        applyFilters()
        updateTabPills()
        updateHeaderButtons()
        rebuildListRows()
        if tab == .airdrop {
            window?.makeFirstResponder(self)
        } else {
            window?.makeFirstResponder(searchField)
        }
    }

    private func updateTabPills() {
        wifiTabBtn.isSelected = (activeTab == .wifi)
        btTabBtn.isSelected = (activeTab == .bluetooth)
        adTabBtn.isSelected = (activeTab == .airdrop)

        let wifiTitle: String
        if !telemetry.powerOn {
            wifiTitle = "Off"
        } else if let ssid = telemetry.currentSSID, !ssid.isEmpty {
            wifiTitle = ssid
        } else {
            wifiTitle = "Wi-Fi"
        }
        wifiTabBtn.update(
            symbol: telemetry.powerOn ? "wifi" : "wifi.slash",
            title: wifiTitle
        )

        let connBTCount = allBT.filter(\.connected).count
        let btBadge = btPowerOn && connBTCount > 0 ? "\(connBTCount)" : ""
        btTabBtn.update(
            symbol: btPowerOn ? "wave.3.right" : "nosign",
            title: "BT",
            badge: btBadge
        )

        adTabBtn.update(
            symbol: airDropMode.symbolName,
            title: airDropMode.shortLabel
        )
    }

    private func updateTelemetryUI() {
        if !telemetry.powerOn {
            pingChip.stringValue = "OFF"
            pingChip.textColor = theme.red
        } else if let ms = telemetry.pingMs {
            pingChip.stringValue = "\(ms) ms"
            pingChip.textColor = ms > 150 ? theme.red : (ms > 60 ? theme.orange : theme.green)
        } else {
            pingChip.stringValue = "-- ms"
            pingChip.textColor = theme.textMuted
        }

        if telemetry.channel >= 32 {
            bandChip.stringValue = "5GHz·ch\(telemetry.channel)"
            bandChip.textColor = theme.accentLight
        } else if telemetry.channel > 0 {
            bandChip.stringValue = "2.4G·ch\(telemetry.channel)"
            bandChip.textColor = theme.accentLight
        } else {
            bandChip.stringValue = telemetry.powerOn ? "Wi-Fi" : "Radio Off"
            bandChip.textColor = theme.textMuted
        }

        ipChip.stringValue = telemetry.lanIP
        ipChip.textColor = telemetry.lanIP == "--" ? theme.textMuted : theme.textPrimary

        vpnChip.stringValue = telemetry.vpnActive ? "VPN ON" : "VPN Off"
        vpnChip.textColor = telemetry.vpnActive ? theme.green : theme.textMuted
    }

    private func updateHeaderButtons() {
        switch activeTab {
        case .wifi:
            sectionTitle.stringValue = "Wi-Fi Networks"
            refreshBtn.isHidden = false
            powerBtn.isHidden = false
            powerBtn.isToggledOn = telemetry.powerOn
            powerBtn.accentTint = telemetry.powerOn ? theme.green : theme.red
            powerBtn.update(symbol: "power", title: telemetry.powerOn ? "ON" : "OFF")
            searchWrap.isHidden = !passwordWrap.isHidden ? true : false
            searchField.placeholderAttributedString = NSAttributedString(
                string: "Search Wi-Fi networks...",
                attributes: [.foregroundColor: theme.textMuted, .font: BarTheme.monoFont(size: 11.5)]
            )
            footerHintLabel.stringValue = "↑↓ Move · ⏎ Connect · ⇥ Switch Tab · Esc Close"
        case .bluetooth:
            sectionTitle.stringValue = "Bluetooth Devices"
            refreshBtn.isHidden = false
            powerBtn.isHidden = false
            powerBtn.isToggledOn = btPowerOn
            powerBtn.accentTint = btPowerOn ? theme.blue : theme.red
            powerBtn.update(symbol: "power", title: btPowerOn ? "ON" : "OFF")
            searchWrap.isHidden = false
            searchField.placeholderAttributedString = NSAttributedString(
                string: "Filter Bluetooth devices...",
                attributes: [.foregroundColor: theme.textMuted, .font: BarTheme.monoFont(size: 11.5)]
            )
            footerHintLabel.stringValue = "↑↓ Move · ⏎ Connect/Disconnect · ⇥ Switch · Esc Close"
        case .airdrop:
            sectionTitle.stringValue = "AirDrop Visibility"
            refreshBtn.isHidden = true
            powerBtn.isHidden = false
            powerBtn.isToggledOn = true
            powerBtn.accentTint = theme.accent
            powerBtn.update(symbol: "arrow.up.right", title: "Open Finder")
            searchWrap.isHidden = true
            footerHintLabel.stringValue = "↑↓ Mode · ⏎ Apply · 1/2/3 Quick Pick · Esc Close"
        }
        updateScrollTopConstraint()
    }

    private func updateScrollTopConstraint() {
        NSLayoutConstraint.deactivate([
            scrollTopToSearchConstraint,
            scrollTopToPasswordConstraint,
            scrollTopToSectionConstraint
        ])
        if !passwordWrap.isHidden {
            scrollTopToPasswordConstraint.isActive = true
        } else if !searchWrap.isHidden {
            scrollTopToSearchConstraint.isActive = true
        } else {
            scrollTopToSectionConstraint.isActive = true
        }
        needsLayout = true
    }

    private func applyFilters() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            filteredWiFi = allWiFi.filter { $0.inRange || $0.isCurrent }
            if filteredWiFi.isEmpty {
                filteredWiFi = allWiFi
            }
            filteredBT = allBT
        } else {
            filteredWiFi = allWiFi.filter { $0.ssid.lowercased().contains(q) }
            filteredBT = allBT.filter {
                $0.name.lowercased().contains(q) || $0.minorType.lowercased().contains(q)
            }
        }
        let maxCount = currentRowCount()
        if maxCount == 0 {
            selectedIndex = 0
        } else {
            selectedIndex = min(max(0, selectedIndex), maxCount - 1)
        }
    }

    private func currentRowCount() -> Int {
        switch activeTab {
        case .wifi: return filteredWiFi.count
        case .bluetooth: return filteredBT.count
        case .airdrop: return AirDropMode.allCases.count + 1 // 3 modes + Open AirDrop row
        }
    }

    // MARK: - Row Rendering

    private func rebuildListRows() {
        var rowIdx = 0
        func nextRow() -> ItemPillRow {
            let row: ItemPillRow
            if rowIdx < listRowViews.count {
                row = listRowViews[rowIdx]
                row.isHidden = false
            } else {
                row = ItemPillRow(theme: theme)
                row.translatesAutoresizingMaskIntoConstraints = false
                listStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                listRowViews.append(row)
            }
            rowIdx += 1
            return row
        }

        switch activeTab {
        case .wifi:
            if !telemetry.powerOn {
                let row = nextRow()
                row.configure(
                    symbol: "wifi.slash",
                    title: "Wi-Fi is turned off",
                    subtitle: "Press Enter or click Turn On to scan networks",
                    badge: "OFF",
                    rightSymbol: "power",
                    active: false,
                    tint: theme.red
                )
                row.onHover = { [weak self] in self?.updateSelection(to: 0) }
                row.onClick = { [weak self] in self?.toggleActivePower() }
            } else if filteredWiFi.isEmpty {
                let row = nextRow()
                row.configure(
                    symbol: "wifi.exclamationmark",
                    title: isScanningWiFi ? "Scanning nearby networks..." : "No matching networks",
                    subtitle: "Try clearing search or clicking refresh",
                    badge: nil,
                    rightSymbol: "arrow.clockwise",
                    active: false
                )
                row.onHover = { [weak self] in self?.updateSelection(to: 0) }
                row.onClick = { [weak self] in self?.triggerRefresh() }
            } else {
                for (idx, net) in filteredWiFi.enumerated() {
                    let row = nextRow()
                    let sym: String
                    switch net.signalLevel {
                    case 3: sym = "wifi"
                    case 2: sym = "wifi"
                    case 1: sym = "wifi.exclamationmark"
                    default: sym = "wifi.slash"
                    }
                    var meta: [String] = []
                    if !net.bandLabel.isEmpty { meta.append(net.bandLabel) }
                    if net.inRange { meta.append("\(net.rssi) dBm") } else { meta.append("Out of range") }
                    meta.append(net.security)

                    let badge = net.isCurrent ? "ACTIVE" : (net.isSaved ? "SAVED" : nil)
                    let rightSym = net.isCurrent ? "checkmark.circle.fill" : (net.isSecured ? "lock.fill" : "arrow.right")
                    row.configure(
                        symbol: sym,
                        title: net.ssid,
                        subtitle: meta.joined(separator: " · "),
                        badge: badge,
                        rightSymbol: rightSym,
                        active: net.isCurrent,
                        tint: net.isCurrent ? theme.green : nil
                    )
                    row.onHover = { [weak self] in self?.updateSelection(to: idx) }
                    row.onClick = { [weak self] in
                        self?.selectedIndex = idx
                        self?.refreshSelection()
                        self?.activateSelectedRow()
                    }
                }
            }

        case .bluetooth:
            if filteredBT.isEmpty {
                let row = nextRow()
                row.configure(
                    symbol: "wave.3.right",
                    title: btPowerOn ? "No paired Bluetooth devices" : "Bluetooth is turned off",
                    subtitle: btPowerOn ? "Pair devices in System Settings" : "Click ON above or open Settings",
                    badge: btPowerOn ? nil : "OFF",
                    rightSymbol: "arrow.up.right",
                    active: false
                )
                row.onHover = { [weak self] in self?.updateSelection(to: 0) }
                row.onClick = { [weak self] in
                    self?.btService.openBluetoothSettings()
                }
            } else {
                for (idx, dev) in filteredBT.enumerated() {
                    let row = nextRow()
                    var subParts: [String] = []
                    if !dev.minorType.isEmpty { subParts.append(dev.minorType) }
                    subParts.append(dev.connected ? "Connected" : "Paired")
                    if let rssi = dev.rssi { subParts.append("\(rssi) dBm") }

                    let badge = dev.battery ?? (dev.connected ? "ON" : nil)
                    let rightSym = dev.connected ? "link.circle.fill" : "arrow.right"
                    row.configure(
                        symbol: dev.sfSymbolName,
                        title: dev.name,
                        subtitle: subParts.joined(separator: " · "),
                        badge: badge,
                        rightSymbol: rightSym,
                        active: dev.connected,
                        tint: dev.connected ? theme.blue : nil
                    )
                    row.onHover = { [weak self] in self?.updateSelection(to: idx) }
                    row.onClick = { [weak self] in
                        self?.selectedIndex = idx
                        self?.refreshSelection()
                        self?.activateSelectedRow()
                    }
                }
            }

        case .airdrop:
            for (idx, mode) in AirDropMode.allCases.enumerated() {
                let row = nextRow()
                let isActive = (mode == airDropMode)
                let desc: String
                switch mode {
                case .off: desc = "Hide Mac from AirDrop transfers"
                case .contactsOnly: desc = "Visible to saved contacts"
                case .everyone: desc = "Visible to nearby Apple devices"
                }
                row.configure(
                    symbol: mode.symbolName,
                    title: mode.detailLabel,
                    subtitle: desc,
                    badge: isActive ? "ACTIVE" : "\(idx + 1)",
                    rightSymbol: isActive ? "checkmark.circle.fill" : "arrow.right",
                    active: isActive,
                    tint: isActive ? theme.accent : nil
                )
                row.onHover = { [weak self] in self?.updateSelection(to: idx) }
                row.onClick = { [weak self] in
                    self?.selectedIndex = idx
                    self?.refreshSelection()
                    self?.activateSelectedRow()
                }
            }

            let finderIdx = AirDropMode.allCases.count
            let openRow = nextRow()
            let radioStatus = "Wi-Fi \(telemetry.powerOn ? "On" : "Off") · BT \(btPowerOn ? "On" : "Off")"
            openRow.configure(
                symbol: "paperplane.fill",
                title: "Open AirDrop in Finder",
                subtitle: "Send files · \(radioStatus)",
                badge: "DROP",
                rightSymbol: "arrow.up.right",
                active: false
            )
            openRow.onHover = { [weak self] in self?.updateSelection(to: finderIdx) }
            openRow.onClick = { [weak self] in
                self?.airDropService.openAirDropWindow()
                self?.onRequestClose?()
            }
        }

        for extra in rowIdx..<listRowViews.count {
            listRowViews[extra].isHidden = true
        }
        refreshSelection()
    }

    private func visibleRowCount() -> Int {
        switch activeTab {
        case .wifi: return (!telemetry.powerOn || filteredWiFi.isEmpty) ? 1 : filteredWiFi.count
        case .bluetooth: return filteredBT.isEmpty ? 1 : filteredBT.count
        case .airdrop: return AirDropMode.allCases.count + 1
        }
    }

    private func updateSelection(to idx: Int) {
        if let lockPt = lastKeyboardMouseLocation {
            let cur = NSEvent.mouseLocation
            if hypot(cur.x - lockPt.x, cur.y - lockPt.y) < 3.0 {
                return
            }
            lastKeyboardMouseLocation = nil
        }
        let count = visibleRowCount()
        guard idx >= 0 && idx < count && selectedIndex != idx else { return }
        selectedIndex = idx
        refreshSelection(scrollToTarget: false)
    }

    private func refreshSelection(scrollToTarget: Bool = true) {
        let count = visibleRowCount()
        for (idx, row) in listRowViews.enumerated() where idx < count && !row.isHidden {
            row.isSelected = (idx == selectedIndex)
        }
        guard scrollToTarget,
              selectedIndex >= 0,
              selectedIndex < count,
              selectedIndex < listRowViews.count else { return }

        // listDoc is flipped (top-down) while listStack is unflipped (bottom-up).
        listDoc.layoutSubtreeIfNeeded()
        let target = listRowViews[selectedIndex]
        let rectInDoc = listDoc.convert(target.bounds, from: target)
        let clip = scrollView.contentView
        var origin = clip.bounds.origin
        let visH = clip.bounds.height
        let maxY = max(0, listDoc.bounds.height - visH)
        let topPad: CGFloat = 2
        let bottomPad: CGFloat = 4

        if selectedIndex == 0 {
            origin.y = 0
        } else if rectInDoc.minY < origin.y + topPad {
            origin.y = max(0, rectInDoc.minY - topPad)
        } else if rectInDoc.maxY > origin.y + visH - bottomPad {
            origin.y = min(maxY, rectInDoc.maxY - visH + bottomPad)
        }

        if abs(origin.y - clip.bounds.origin.y) > 0.5 {
            clip.setBoundsOrigin(origin)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    // MARK: - Actions (Connect / Power / Password)

    private func toggleActivePower() {
        switch activeTab {
        case .wifi:
            let next = !telemetry.powerOn
            setStatus(next ? "Turning Wi-Fi On..." : "Turning Wi-Fi Off...", color: theme.accentLight)
            wifiService.setPower(next) { [weak self] ok, err in
                guard let self = self else { return }
                if ok {
                    self.telemetry.powerOn = next
                    if !next {
                        self.telemetry.currentSSID = nil
                        self.telemetry.lanIP = "--"
                        self.telemetry.channel = 0
                    }
                    self.updateHeaderButtons()
                    self.updateTelemetryUI()
                    self.updateTabPills()
                    if next {
                        self.triggerWiFiScan(silent: false)
                    } else {
                        self.rebuildListRows()
                        self.setStatus("Wi-Fi Off", color: self.theme.textMuted)
                    }
                } else {
                    self.setStatus(err ?? "Failed to toggle Wi-Fi", color: self.theme.red)
                }
            }
        case .bluetooth:
            let next = !btPowerOn
            setStatus(next ? "Enabling Bluetooth..." : "Disabling Bluetooth...", color: theme.accentLight)
            btService.togglePower(next) { [weak self] outcome in
                guard let self = self else { return }
                switch outcome {
                case .ok(let msg):
                    self.refreshBluetoothState()
                    self.setStatus(msg, color: self.theme.green)
                case .permissionDenied(let msg), .timedOut(let msg):
                    self.setStatus(msg, color: self.theme.orange, settingsURL: "x-apple.systempreferences:com.apple.BluetoothSettings")
                case .failed(let msg):
                    self.setStatus(msg, color: self.theme.red)
                }
            }
        case .airdrop:
            airDropService.openAirDropWindow()
            onRequestClose?()
        }
    }

    private func activateSelectedRow() {
        switch activeTab {
        case .wifi:
            if !telemetry.powerOn {
                toggleActivePower()
                return
            }
            guard !filteredWiFi.isEmpty, selectedIndex < filteredWiFi.count else {
                triggerWiFiScan(silent: false)
                return
            }
            let net = filteredWiFi[selectedIndex]
            if net.isVerifiedCurrent {
                setStatus("Already connected to \(net.ssid)", color: theme.green)
                return
            }
            connectWiFi(net, password: nil)

        case .bluetooth:
            guard !filteredBT.isEmpty, selectedIndex < filteredBT.count else {
                btService.openBluetoothSettings()
                return
            }
            let dev = filteredBT[selectedIndex]
            setStatus(dev.connected ? "Disconnecting \(dev.name)..." : "Connecting to \(dev.name)...", color: theme.accentLight)
            btService.toggleDeviceConnection(dev) { [weak self] outcome in
                guard let self = self else { return }
                switch outcome {
                case .ok(let msg):
                    self.setStatus(msg, color: self.theme.green)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        self.refreshBluetoothState()
                    }
                case .permissionDenied(let msg), .timedOut(let msg):
                    self.setStatus(msg, color: self.theme.orange, settingsURL: "x-apple.systempreferences:com.apple.BluetoothSettings")
                case .failed(let msg):
                    self.setStatus(msg, color: self.theme.red)
                }
            }

        case .airdrop:
            let modes = AirDropMode.allCases
            if selectedIndex < modes.count {
                let target = modes[selectedIndex]
                setStatus("Setting AirDrop to \(target.detailLabel)...", color: theme.accentLight)
                airDropService.setMode(target) { [weak self] actual, err in
                    guard let self = self else { return }
                    self.airDropMode = actual
                    self.updateTabPills()
                    if self.activeTab == .airdrop {
                        self.rebuildListRows()
                    }
                    if let err = err {
                        self.setStatus(err, color: self.theme.red)
                    } else {
                        self.setStatus("AirDrop: \(actual.detailLabel)", color: self.theme.green)
                    }
                }
            } else {
                airDropService.openAirDropWindow()
                onRequestClose?()
            }
        }
    }

    private func connectWiFi(_ net: WiFiNetworkInfo, password: String?) {
        guard !isConnecting else { return }
        isConnecting = true
        connectGeneration += 1
        let gen = connectGeneration
        setStatus("Connecting to \(net.ssid)...", color: theme.accentLight)
        wifiService.connect(to: net, password: password) { [weak self] outcome in
            guard let self = self, gen == self.connectGeneration else { return }
            self.isConnecting = false
            switch outcome {
            case .connected(let msg):
                self.hidePasswordPrompt()
                self.setStatus(msg, color: self.theme.green)
                self.triggerWiFiScan(silent: true)
                self.wifiService.fetchPingAsync { [weak self] ms in
                    self?.telemetry.pingMs = ms
                    self?.updateTelemetryUI()
                }
            case .needsPassword(_, let hint):
                if self.activeTab == .wifi {
                    self.showPasswordPrompt(for: net, hint: hint)
                }
            case .failed(let msg):
                self.setStatus(msg, color: self.theme.red)
            }
        }
    }

    func showPasswordPrompt(for net: WiFiNetworkInfo, hint: String?) {
        pendingPasswordNetwork = net
        passwordPromptLabel.stringValue = "Password for \(net.ssid)"
        passwordField.stringValue = ""
        passwordWrap.isHidden = false
        searchWrap.isHidden = true
        updateScrollTopConstraint()
        setStatus(hint ?? "Enter Wi-Fi password and press Enter", color: hint != nil ? theme.orange : theme.accentLight)
        window?.makeFirstResponder(passwordField)
    }

    private func hidePasswordPrompt() {
        guard !passwordWrap.isHidden else { return }
        pendingPasswordNetwork = nil
        passwordField.stringValue = ""
        passwordWrap.isHidden = true
        updateHeaderButtons()
        if activeTab != .airdrop {
            window?.makeFirstResponder(searchField)
        }
    }

    private func submitInlinePassword() {
        guard let target = pendingPasswordNetwork else { return }
        let pwd = passwordField.stringValue
        guard !pwd.isEmpty else {
            setStatus("Password cannot be empty", color: theme.orange)
            return
        }
        connectWiFi(target, password: pwd)
    }

    private func setStatus(_ msg: String, color: NSColor, settingsURL: String? = nil) {
        statusLabel.stringValue = msg
        statusLabel.textColor = color
        statusActionURL = settingsURL
        settingsActionBtn.isHidden = (settingsURL == nil)
    }

    private func openActionSettings() {
        guard let raw = statusActionURL, let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - NSTextFieldDelegate & Keyboard Navigation

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === searchField else { return }
        applyFilters()
        rebuildListRows()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === passwordField {
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                submitInlinePassword()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                hidePasswordPrompt()
                setStatus("", color: theme.textMuted)
                return true
            }
            return false
        }

        if control === searchField {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                moveSelection(delta: -1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                moveSelection(delta: 1)
                return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                activateSelectedRow()
                return true
            case #selector(NSResponder.insertTab(_:)):
                cycleTab(delta: 1)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                cycleTab(delta: -1)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if !searchField.stringValue.isEmpty {
                    searchField.stringValue = ""
                    applyFilters()
                    rebuildListRows()
                } else {
                    onRequestClose?()
                }
                return true
            default:
                return false
            }
        }
        return false
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            if !passwordWrap.isHidden {
                hidePasswordPrompt()
            } else {
                onRequestClose?()
            }
        case 126: // Up
            moveSelection(delta: -1)
        case 125: // Down
            moveSelection(delta: 1)
        case 123: // Left
            cycleTab(delta: -1)
        case 124, 48: // Right or Tab
            let delta = event.modifierFlags.contains(.shift) ? -1 : 1
            cycleTab(delta: delta)
        case 36, 76: // Return / Enter
            if !passwordWrap.isHidden {
                submitInlinePassword()
            } else {
                activateSelectedRow()
            }
        default:
            if let ch = event.charactersIgnoringModifiers {
                switch ch {
                case "1": switchTab(.wifi)
                case "2": switchTab(.bluetooth)
                case "3": switchTab(.airdrop)
                default: super.keyDown(with: event)
                }
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private func moveSelection(delta: Int) {
        let count = visibleRowCount()
        guard count > 0 else { return }
        lastKeyboardMouseLocation = NSEvent.mouseLocation
        selectedIndex = (selectedIndex + delta + count) % count
        refreshSelection(scrollToTarget: true)
    }

    private func cycleTab(delta: Int) {
        let tabs = HubTab.allCases
        let next = (activeTab.rawValue + delta + tabs.count) % tabs.count
        if let t = HubTab(rawValue: next) {
            switchTab(t)
        }
    }
}
