import AppKit
import QuartzCore

private let pidFilePath = "/tmp/arona_launcher.pid"

func toggleExistingInstanceIfRunning() -> Bool {
    let myPid = getpid()
    guard let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
          let oldPid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          oldPid > 0, oldPid != myPid else {
        return false
    }
    if kill(oldPid, 0) == 0 {
        kill(oldPid, SIGUSR1)
        return true
    }
    return false
}

func writePidFile() {
    try? "\(getpid())".write(toFile: pidFilePath, atomically: true, encoding: .utf8)
}

func cleanupPidFile() {
    let myPid = "\(getpid())"
    if let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
       raw.trimmingCharacters(in: .whitespacesAndNewlines) == myPid {
        try? FileManager.default.removeItem(atPath: pidFilePath)
    }
}

final class FlippedDocView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Expanded-Bar Quick Launch Pill

final class QuickAppPill: NSView {
    let entry: LaunchEntry
    private let theme: BarTheme
    private let bgLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var onClick: (() -> Void)?

    init(entry: LaunchEntry, icon: NSImage, theme: BarTheme) {
        self.entry = entry
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        bgLayer.cornerRadius = 9
        layer?.addSublayer(bgLayer)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.0
        layer?.addSublayer(borderLayer)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.stringValue = Self.shortTitle(entry.name)
        nameLabel.font = BarTheme.monoFont(size: 10.5, weight: .semibold)
        nameLabel.maximumNumberOfLines = 1
        nameLabel.usesSingleLineMode = true
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        render()
    }

    required init?(coder: NSCoder) { nil }

    private static func shortTitle(_ name: String) -> String {
        if name.localizedCaseInsensitiveContains("Antigravity") { return "Antigravity" }
        if name.localizedCaseInsensitiveContains("Brave") { return "Brave" }
        return name
    }

    override func layout() {
        super.layout()
        bgLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 9, cornerHeight: 9, transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        render()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        render()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isHovered {
            bgLayer.backgroundColor = theme.accent.withAlphaComponent(0.22).cgColor
            borderLayer.strokeColor = theme.accent.withAlphaComponent(0.75).cgColor
            nameLabel.textColor = theme.textPrimary
        } else {
            bgLayer.backgroundColor = theme.pillIdle.cgColor
            borderLayer.strokeColor = theme.borderSubtle.cgColor
            nameLabel.textColor = theme.textMuted
        }
        CATransaction.commit()
    }
}

// MARK: - Launcher Result Row

final class LaunchResultRow: NSView {
    private let theme: BarTheme
    private let bgLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let badgeWrap = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let returnHint = NSTextField(labelWithString: "⏎")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    var isSelected = false {
        didSet { render() }
    }
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?

    init(theme: BarTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        bgLayer.cornerRadius = 10
        layer?.addSublayer(bgLayer)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.0
        layer?.addSublayer(borderLayer)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1.5
        addSubview(textStack)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = BarTheme.monoFont(size: 13.0, weight: .semibold)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = false
        titleLabel.lineBreakMode = .byTruncatingTail
        textStack.addArrangedSubview(titleLabel)

        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.font = BarTheme.monoFont(size: 10.5, weight: .regular)
        subLabel.maximumNumberOfLines = 1
        subLabel.usesSingleLineMode = false
        subLabel.lineBreakMode = .byTruncatingMiddle
        textStack.addArrangedSubview(subLabel)

        badgeWrap.translatesAutoresizingMaskIntoConstraints = false
        badgeWrap.wantsLayer = true
        badgeWrap.layer?.cornerRadius = 5
        addSubview(badgeWrap)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = BarTheme.monoFont(size: 9.5, weight: .bold)
        badgeLabel.maximumNumberOfLines = 1
        badgeLabel.usesSingleLineMode = true
        badgeWrap.addSubview(badgeLabel)

        returnHint.translatesAutoresizingMaskIntoConstraints = false
        returnHint.font = BarTheme.monoFont(size: 11.5, weight: .bold)
        returnHint.textColor = theme.accentLight
        addSubview(returnHint)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 26),
            iconView.heightAnchor.constraint(equalToConstant: 26),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 11),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: badgeWrap.leadingAnchor, constant: -8),

            returnHint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            returnHint.centerYAnchor.constraint(equalTo: centerYAnchor),

            badgeWrap.trailingAnchor.constraint(equalTo: returnHint.leadingAnchor, constant: -8),
            badgeWrap.centerYAnchor.constraint(equalTo: centerYAnchor),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeWrap.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeWrap.trailingAnchor, constant: -6),
            badgeLabel.topAnchor.constraint(equalTo: badgeWrap.topAnchor, constant: 3),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeWrap.bottomAnchor, constant: -3)
        ])

        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { nil }

    func configure(entry: LaunchEntry, icon: NSImage) {
        iconView.image = icon
        titleLabel.stringValue = entry.name
        subLabel.stringValue = entry.subtitle
        switch entry.kind {
        case .app: badgeLabel.stringValue = "APP"
        case .folder: badgeLabel.stringValue = "DIR"
        case .calc: badgeLabel.stringValue = "CALC"
        }
        render()
    }

    override func layout() {
        super.layout()
        bgLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 10, cornerHeight: 10, transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        render()
        onHover?()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        render()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelected {
            bgLayer.backgroundColor = theme.accent.withAlphaComponent(0.20).cgColor
            borderLayer.strokeColor = theme.accent.withAlphaComponent(0.76).cgColor
            titleLabel.textColor = theme.textPrimary
            subLabel.textColor = theme.accentLight.withAlphaComponent(0.85)
            badgeWrap.layer?.backgroundColor = theme.accent.withAlphaComponent(0.26).cgColor
            badgeLabel.textColor = theme.accentLight
            returnHint.isHidden = false
        } else if isHovered {
            bgLayer.backgroundColor = theme.pillHover.cgColor
            borderLayer.strokeColor = theme.accent.withAlphaComponent(0.36).cgColor
            titleLabel.textColor = theme.textPrimary
            subLabel.textColor = theme.textMuted
            badgeWrap.layer?.backgroundColor = theme.textPrimary.withAlphaComponent(0.09).cgColor
            badgeLabel.textColor = theme.textMuted
            returnHint.isHidden = true
        } else {
            bgLayer.backgroundColor = theme.pillIdle.cgColor
            borderLayer.strokeColor = theme.borderSubtle.cgColor
            titleLabel.textColor = theme.textPrimary.withAlphaComponent(0.92)
            subLabel.textColor = theme.textMuted
            badgeWrap.layer?.backgroundColor = theme.textPrimary.withAlphaComponent(0.06).cgColor
            badgeLabel.textColor = theme.textMuted
            returnHint.isHidden = true
        }
        CATransaction.commit()
    }
}

// MARK: - Launcher Controller View

final class LauncherView: NSView, NSTextFieldDelegate {
    private let theme = BarTheme.load()
    private let index = LauncherIndex()

    private let effectView = NSVisualEffectView()
    private let overlayView = NSView()
    private let tintLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    private let searchWrap = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let countWrap = NSView()
    private let countLabel = NSTextField(labelWithString: "")

    private let quickBar = NSStackView()
    private let quickBarDivider = NSView()
    private let scrollView = NSScrollView()
    private let listDoc = FlippedDocView()
    private let listStack = NSStackView()
    private let footerLabel = NSTextField(labelWithString: "↑↓ Navigate · ⏎ Open · ⌘1–6 Quick Bar · Esc Close")

    private var allEntries: [LaunchEntry] = []
    private var visibleEntries: [LaunchEntry] = []
    private var rowPool: [LaunchResultRow] = []
    private var iconCache: [String: NSImage] = [:]
    private var selectedIndex = 0
    private var lastKeyboardMouseLocation: NSPoint?
    private var maxDisplayRows = 16

    private var scrollTopConstraint: NSLayoutConstraint!

    var onRequestClose: (() -> Void)?
    var onLaunchStarted: (() -> Void)?
    var preferredTargetSpace: Int = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        allEntries = index.loadCached()
        visibleEntries = Array(allEntries.prefix(maxDisplayRows))
        setupUI()
        rebuildQuickBar()
        rebuildResultRows()

        index.refreshInBackground { [weak self] fresh in
            guard let self = self else { return }
            if fresh != self.allEntries {
                self.allEntries = fresh
                self.updateQuery(self.searchField.stringValue)
                self.rebuildQuickBar()
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    private func setupUI() {
        let radius: CGFloat = 16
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

        // Top search pill
        searchWrap.translatesAutoresizingMaskIntoConstraints = false
        searchWrap.wantsLayer = true
        searchWrap.layer?.cornerRadius = 11
        searchWrap.layer?.backgroundColor = theme.surfaceBg.withAlphaComponent(0.58).cgColor
        searchWrap.layer?.borderWidth = 1.0
        searchWrap.layer?.borderColor = theme.accent.withAlphaComponent(0.45).cgColor
        addSubview(searchWrap)

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?.withSymbolConfiguration(cfg)
        searchIcon.contentTintColor = theme.accent
        searchWrap.addSubview(searchIcon)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = BarTheme.monoFont(size: 14.5, weight: .medium)
        searchField.textColor = theme.textPrimary
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Search apps, folders or math...",
            attributes: [
                .foregroundColor: theme.textMuted,
                .font: BarTheme.monoFont(size: 13.5, weight: .regular)
            ]
        )
        searchField.delegate = self
        searchWrap.addSubview(searchField)

        countWrap.translatesAutoresizingMaskIntoConstraints = false
        countWrap.wantsLayer = true
        countWrap.layer?.cornerRadius = 6
        countWrap.layer?.backgroundColor = theme.accent.withAlphaComponent(0.18).cgColor
        searchWrap.addSubview(countWrap)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = BarTheme.monoFont(size: 10.0, weight: .bold)
        countLabel.textColor = theme.accentLight
        countWrap.addSubview(countLabel)

        // Quick-access expanded bar pill strip
        quickBar.translatesAutoresizingMaskIntoConstraints = false
        quickBar.orientation = .horizontal
        quickBar.alignment = .centerY
        quickBar.spacing = 6
        addSubview(quickBar)

        quickBarDivider.translatesAutoresizingMaskIntoConstraints = false
        quickBarDivider.wantsLayer = true
        quickBarDivider.layer?.backgroundColor = theme.accent.withAlphaComponent(0.16).cgColor
        addSubview(quickBarDivider)

        // Results list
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

        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        footerLabel.font = BarTheme.monoFont(size: 9.5, weight: .regular)
        footerLabel.textColor = theme.textMuted.withAlphaComponent(0.75)
        footerLabel.alignment = .center
        addSubview(footerLabel)

        scrollTopConstraint = scrollView.topAnchor.constraint(equalTo: quickBarDivider.bottomAnchor, constant: 8)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: bottomAnchor),

            searchWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            searchWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            searchWrap.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            searchWrap.heightAnchor.constraint(equalToConstant: 40),

            searchIcon.leadingAnchor.constraint(equalTo: searchWrap.leadingAnchor, constant: 12),
            searchIcon.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),

            countWrap.trailingAnchor.constraint(equalTo: searchWrap.trailingAnchor, constant: -10),
            countWrap.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),

            countLabel.leadingAnchor.constraint(equalTo: countWrap.leadingAnchor, constant: 7),
            countLabel.trailingAnchor.constraint(equalTo: countWrap.trailingAnchor, constant: -7),
            countLabel.topAnchor.constraint(equalTo: countWrap.topAnchor, constant: 3),
            countLabel.bottomAnchor.constraint(equalTo: countWrap.bottomAnchor, constant: -3),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 9),
            searchField.trailingAnchor.constraint(equalTo: countWrap.leadingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: searchWrap.centerYAnchor),

            quickBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            quickBar.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            quickBar.topAnchor.constraint(equalTo: searchWrap.bottomAnchor, constant: 9),
            quickBar.heightAnchor.constraint(equalToConstant: 28),

            quickBarDivider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            quickBarDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            quickBarDivider.topAnchor.constraint(equalTo: quickBar.bottomAnchor, constant: 9),
            quickBarDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollTopConstraint,
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            scrollView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            listDoc.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            listStack.leadingAnchor.constraint(equalTo: listDoc.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: listDoc.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: listDoc.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: listDoc.bottomAnchor, constant: -4),

            footerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            footerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            footerLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])
    }

    override func layout() {
        super.layout()
        tintLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 16, cornerHeight: 16, transform: nil)
    }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    private func iconFor(_ entry: LaunchEntry) -> NSImage {
        if entry.kind == .calc {
            if let sym = NSImage(systemSymbolName: "equal.square.fill", accessibilityDescription: "Calc") {
                return sym
            }
        }
        if let cached = iconCache[entry.path] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: entry.path)
        iconCache[entry.path] = img
        return img
    }

    private func rebuildQuickBar() {
        for v in quickBar.arrangedSubviews {
            quickBar.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let pinned = index.pinnedEntries(from: allEntries)
        for item in pinned {
            let pill = QuickAppPill(entry: item, icon: iconFor(item), theme: theme)
            pill.onClick = { [weak self] in
                self?.launch(item)
            }
            quickBar.addArrangedSubview(pill)
        }
    }

    private func updateQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = index.search(query, in: allEntries)
        visibleEntries = Array(matches.prefix(maxDisplayRows))
        selectedIndex = 0
        lastKeyboardMouseLocation = nil

        countLabel.stringValue = "\(matches.count)"

        let hideQuick = !trimmed.isEmpty
        quickBar.isHidden = hideQuick
        quickBarDivider.isHidden = hideQuick
        scrollTopConstraint.isActive = false
        scrollTopConstraint = scrollView.topAnchor.constraint(
            equalTo: hideQuick ? searchWrap.bottomAnchor : quickBarDivider.bottomAnchor,
            constant: 8
        )
        scrollTopConstraint.isActive = true

        rebuildResultRows()
    }

    private func rebuildResultRows() {
        countLabel.stringValue = "\(visibleEntries.count)"
        while rowPool.count < visibleEntries.count {
            let row = LaunchResultRow(theme: theme)
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            rowPool.append(row)
        }

        for (i, row) in rowPool.enumerated() {
            if i < visibleEntries.count {
                let entry = visibleEntries[i]
                row.isHidden = false
                row.configure(entry: entry, icon: iconFor(entry))
                row.onHover = { [weak self] in
                    guard let self = self else { return }
                    if let lockPt = self.lastKeyboardMouseLocation {
                        let cur = NSEvent.mouseLocation
                        if hypot(cur.x - lockPt.x, cur.y - lockPt.y) < 3.0 {
                            return
                        }
                        self.lastKeyboardMouseLocation = nil
                    }
                    guard self.selectedIndex != i else { return }
                    self.selectedIndex = i
                    self.refreshSelection(scrollToTarget: false)
                }
                row.onClick = { [weak self] in
                    self?.launch(entry)
                }
            } else {
                row.isHidden = true
            }
        }
        refreshSelection(scrollToTarget: true)
    }

    private func refreshSelection(scrollToTarget: Bool = true) {
        for (i, row) in rowPool.enumerated() where !row.isHidden {
            row.isSelected = (i == selectedIndex)
        }
        guard scrollToTarget,
              selectedIndex >= 0,
              selectedIndex < visibleEntries.count,
              selectedIndex < rowPool.count else { return }

        // listDoc is flipped (top-down) while listStack is unflipped (bottom-up),
        // so convert the target row bounds explicitly into listDoc coordinates.
        listDoc.layoutSubtreeIfNeeded()
        let target = rowPool[selectedIndex]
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

    private func launchSelected() {
        guard !visibleEntries.isEmpty, selectedIndex < visibleEntries.count else { return }
        launch(visibleEntries[selectedIndex])
    }

    private func queryYabaiJSON(_ args: [String]) -> Any? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/yabai")
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return try? JSONSerialization.jsonObject(with: data, options: [])
    }

    private func runYabaiFireAndForget(_ args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/yabai")
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }

    private func writeLaunchTargetMarker(appName: String, bundleId: String, space: Int, beforeIds: [Int]) {
        guard space > 0 else { return }
        let payload: [String: Any] = [
            "app": appName,
            "bundleId": bundleId,
            "space": space,
            "ts": Date().timeIntervalSince1970,
            "beforeIds": beforeIds,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: []) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/yabai_launch_target.json"), options: .atomic)
        }
    }

    private func normalizedAppName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix(".app") {
            s.removeLast(4)
        }
        return s
    }

    private func appNameMatches(_ winApp: String, targetApp: String) -> Bool {
        let a = normalizedAppName(winApp)
        let b = normalizedAppName(targetApp)
        if a.isEmpty || b.isEmpty { return false }
        if a == b { return true }
        let aliasGroups: [Set<String>] = [
            ["zen", "zen browser"],
            ["brave", "brave browser"],
            ["google chrome", "chrome"],
            ["antigravity", "antigravity ide"],
            ["visual studio code", "code"],
            ["microsoft edge", "edge"],
            ["telegram", "telegram desktop"],
        ]
        return aliasGroups.contains { $0.contains(a) && $0.contains(b) }
    }

    private func launch(_ entry: LaunchEntry) {
        if entry.kind == .calc {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.path, forType: .string)
            onRequestClose?()
            return
        }

        let url = URL(fileURLWithPath: entry.path)
        guard entry.kind == .app else {
            onRequestClose?()
            NSWorkspace.shared.open(url)
            return
        }

        // Hide the launcher panel immediately, but keep the process alive briefly so
        // macOS doesn't bounce focus to a different Space's last active app mid-launch.
        cleanupPidFile()
        onLaunchStarted?()

        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self = self else { return }

            let bundle = Bundle(url: url)
            let bundleId = bundle?.bundleIdentifier ?? ""
            let appName = url.deletingPathExtension().lastPathComponent
            let lowerId = bundleId.lowercased()
            let lowerName = self.normalizedAppName(appName)

            var targetSpace = self.preferredTargetSpace
            if targetSpace <= 0,
               let spDict = self.queryYabaiJSON(["-m", "query", "--spaces", "--space"]) as? [String: Any],
               let idx = spDict["index"] as? Int {
                targetSpace = idx
            }

            let allWins = (self.queryYabaiJSON(["-m", "query", "--windows"]) as? [[String: Any]]) ?? []
            var beforeIds: [Int] = []
            var hasVisibleWindowOnTargetSpace = false
            var hasAnyVisibleAppWindow = false
            for w in allWins {
                guard let wid = w["id"] as? Int else { continue }
                beforeIds.append(wid)
                let wApp = (w["app"] as? String) ?? ""
                let wSpace = (w["space"] as? Int) ?? 0
                let isMin = (w["is-minimized"] as? Bool) ?? false
                let isHid = (w["is-hidden"] as? Bool) ?? false
                if !isMin && !isHid && self.appNameMatches(wApp, targetApp: appName) {
                    hasAnyVisibleAppWindow = true
                    if wSpace == targetSpace {
                        hasVisibleWindowOnTargetSpace = true
                    }
                }
            }

            let runningApps = !bundleId.isEmpty
                ? NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                : []
            let alreadyRunning = !runningApps.isEmpty

            let isZen = lowerName == "zen" || lowerName == "zen browser" || lowerId.contains("zen-browser")
            let isOtherGecko = !isZen && (lowerId.contains("firefox") || lowerId.contains("librewolf")
                || lowerId.contains("floorp") || lowerName == "firefox")
            let isChromiumOrIDE = lowerId.contains("brave") || lowerId.contains("chrome")
                || lowerId.contains("chromium") || lowerId.contains("arc")
                || lowerId.contains("vivaldi") || lowerId.contains("edge")
                || lowerId.contains("opera") || lowerId.contains("antigravity")
                || lowerId.contains("vscode") || lowerId.contains("cursor")
                || lowerId.contains("obsidian")
            let isTerminal = lowerId.contains("kitty") || lowerId.contains("alacritty")
                || lowerId.contains("wezterm") || lowerId.contains("ghostty")
                || lowerId == "com.apple.terminal" || lowerId.contains("iterm")

            let openViaWorkspace = {
                DispatchQueue.main.async {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = true
                    NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
                }
            }

            // Case A: Cold start or app running in background with 0 visible windows -> open normally (restores Zen's single tabbed window)
            if !alreadyRunning || !hasAnyVisibleAppWindow {
                if targetSpace > 0 {
                    self.writeLaunchTargetMarker(
                        appName: appName,
                        bundleId: bundleId,
                        space: targetSpace,
                        beforeIds: beforeIds
                    )
                }
                openViaWorkspace()
            // Case B: App already has a visible window on another space -> open a new window on targetSpace for multi-window apps
            } else if !hasVisibleWindowOnTargetSpace && targetSpace > 0 {
                if isZen, let execURL = bundle?.executableURL {
                    self.writeLaunchTargetMarker(
                        appName: appName,
                        bundleId: bundleId,
                        space: targetSpace,
                        beforeIds: beforeIds
                    )
                    let proc = Process()
                    proc.executableURL = execURL
                    proc.arguments = ["--browser"]
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = FileHandle.nullDevice
                    try? proc.run()
                } else if isOtherGecko, let execURL = bundle?.executableURL {
                    self.writeLaunchTargetMarker(
                        appName: appName,
                        bundleId: bundleId,
                        space: targetSpace,
                        beforeIds: beforeIds
                    )
                    let proc = Process()
                    proc.executableURL = execURL
                    proc.arguments = ["--new-window", "about:newtab"]
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = FileHandle.nullDevice
                    try? proc.run()
                } else if isChromiumOrIDE {
                    self.writeLaunchTargetMarker(
                        appName: appName,
                        bundleId: bundleId,
                        space: targetSpace,
                        beforeIds: beforeIds
                    )
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    proc.arguments = ["-n", "-a", entry.path, "--args", "--new-window"]
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = FileHandle.nullDevice
                    try? proc.run()
                } else if isTerminal {
                    self.writeLaunchTargetMarker(
                        appName: appName,
                        bundleId: bundleId,
                        space: targetSpace,
                        beforeIds: beforeIds
                    )
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    proc.arguments = ["-n", "-a", entry.path]
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = FileHandle.nullDevice
                    try? proc.run()
                } else {
                    openViaWorkspace()
                }
            // Case C: App already has a visible window on targetSpace -> just activate it
            } else {
                openViaWorkspace()
            }

            Thread.sleep(forTimeInterval: 0.10)

            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === searchField else { return }
        updateQuery(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(-1)
            return true
        case #selector(NSResponder.insertTab(_:)):
            moveSelection(1)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            moveSelection(-1)
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            launchSelected()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if !searchField.stringValue.isEmpty {
                searchField.stringValue = ""
                updateQuery("")
            } else {
                onRequestClose?()
            }
            return true
        default:
            return false
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command),
           let ch = event.charactersIgnoringModifiers,
           let num = Int(ch), num >= 1 && num <= 6 {
            let pinned = index.pinnedEntries(from: allEntries)
            if num - 1 < pinned.count {
                launch(pinned[num - 1])
                return true
            }
        }
        if event.modifierFlags.contains(.control), let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "n" { moveSelection(1); return true }
            if ch == "p" { moveSelection(-1); return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func moveSelection(_ delta: Int) {
        let n = visibleEntries.count
        guard n > 0 else { return }
        lastKeyboardMouseLocation = NSEvent.mouseLocation
        selectedIndex = (selectedIndex + delta + n) % n
        refreshSelection(scrollToTarget: true)
    }
}

// MARK: - Window & AppDelegate

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class LauncherAppDelegate: NSObject, NSApplicationDelegate {
    private var panel: LauncherPanel!
    private var launcherView: LauncherView!
    private var sig1Source: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?
    private var globalMouseMonitor: Any?
    private var isClosing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGUSR1, SIG_IGN)
        let s1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        s1.setEventHandler { [weak self] in
            self?.closeAndExit()
        }
        s1.resume()
        sig1Source = s1

        signal(SIGTERM, SIG_IGN)
        let st = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        st.setEventHandler { [weak self] in
            self?.closeAndExit()
        }
        st.resume()
        sigTermSource = st

        writePidFile()

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]

        let width: CGFloat = 620
        let height: CGFloat = 438
        let x = screen.frame.midX - width / 2.0
        let y = screen.frame.midY - height / 2.0 + 40

        panel = LauncherPanel(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: BarTheme.load().isDark ? .darkAqua : .aqua)
        panel.hasShadow = true
        panel.level = .statusBar + 6
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.alphaValue = 0.90

        launcherView = LauncherView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        launcherView.onRequestClose = { [weak self] in
            self?.closeAndExit()
        }
        launcherView.onLaunchStarted = { [weak self] in
            guard let self = self, !self.isClosing else { return }
            self.isClosing = true
            if let mon = self.globalMouseMonitor {
                NSEvent.removeMonitor(mon)
                self.globalMouseMonitor = nil
            }
            self.panel.orderOut(nil)
        }
        panel.contentView = launcherView

        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/yabai")
            proc.arguments = ["-m", "query", "--spaces", "--space"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if let obj = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
               let idx = obj["index"] as? Int {
                DispatchQueue.main.async {
                    self?.launcherView?.preferredTargetSpace = idx
                }
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        launcherView.focusSearch()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.07
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, !self.isClosing else { return }
            if !self.panel.frame.contains(NSEvent.mouseLocation) {
                self.closeAndExit()
            }
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        closeAndExit()
    }

    func closeAndExit() {
        guard !isClosing else { return }
        isClosing = true
        if let mon = globalMouseMonitor {
            NSEvent.removeMonitor(mon)
            globalMouseMonitor = nil
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.07
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            cleanupPidFile()
            NSApp.terminate(nil)
        })
    }
}

if toggleExistingInstanceIfRunning() {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = LauncherAppDelegate()
app.delegate = delegate
app.run()
