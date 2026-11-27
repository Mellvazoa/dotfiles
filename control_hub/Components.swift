import AppKit
import QuartzCore

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Expanded-Bar Style Pill Button

final class BarPillButton: NSView {
    private let theme: BarTheme
    private let bgLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private let badgeWrap = NSView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private let radius: CGFloat

    var isSelected: Bool = false {
        didSet { updateAppearance() }
    }
    var isToggledOn: Bool = false {
        didSet { updateAppearance() }
    }
    var accentTint: NSColor? {
        didSet { updateAppearance() }
    }
    var onClick: (() -> Void)?

    init(
        theme: BarTheme,
        symbol: String? = nil,
        title: String = "",
        badge: String? = nil,
        radius: CGFloat = 10,
        compact: Bool = false
    ) {
        self.theme = theme
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        bgLayer.cornerRadius = radius
        layer?.addSublayer(bgLayer)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.0
        layer?.addSublayer(borderLayer)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = compact ? 5 : 6
        stack.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(stack)

        if let sym = symbol {
            let cfg = NSImage.SymbolConfiguration(pointSize: compact ? 12.0 : 13.0, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: sym, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
            iconView.imageScaling = .scaleProportionallyDown
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: compact ? 14.5 : 15.5),
                iconView.heightAnchor.constraint(equalToConstant: compact ? 14.5 : 15.5)
            ])
            stack.addArrangedSubview(iconView)
        } else {
            iconView.isHidden = true
        }

        titleLabel.font = BarTheme.monoFont(size: compact ? 11.0 : 11.5, weight: .semibold)
        titleLabel.stringValue = title
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.isHidden = title.isEmpty
        stack.addArrangedSubview(titleLabel)

        badgeWrap.wantsLayer = true
        badgeWrap.layer?.cornerRadius = 5
        badgeWrap.translatesAutoresizingMaskIntoConstraints = false
        badgeWrap.setContentHuggingPriority(.required, for: .horizontal)

        badgeLabel.font = BarTheme.monoFont(size: 9.5, weight: .bold)
        badgeLabel.alignment = .center
        badgeLabel.maximumNumberOfLines = 1
        badgeLabel.usesSingleLineMode = false
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeWrap.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeWrap.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeWrap.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeWrap.trailingAnchor, constant: -6),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeWrap.centerYAnchor),
            badgeLabel.topAnchor.constraint(greaterThanOrEqualTo: badgeWrap.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(lessThanOrEqualTo: badgeWrap.bottomAnchor, constant: -2)
        ])
        if let b = badge, !b.isEmpty {
            badgeLabel.stringValue = b
            stack.addArrangedSubview(badgeWrap)
        } else {
            badgeWrap.isHidden = true
        }

        let padH: CGFloat = compact ? 9 : 11
        let padV: CGFloat = compact ? 5 : 7
        let wHug = widthAnchor.constraint(equalTo: stack.widthAnchor, constant: padH * 2)
        wHug.priority = NSLayoutConstraint.Priority(240)
        let hHug = heightAnchor.constraint(equalTo: stack.heightAnchor, constant: padV * 2)
        hHug.priority = NSLayoutConstraint.Priority(240)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: padH),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -padH),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: padV),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -padV),
            wHug,
            hHug
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    func update(symbol: String? = nil, title: String? = nil, badge: String? = nil) {
        if let sym = symbol {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: sym, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
            iconView.isHidden = false
        }
        if let t = title {
            titleLabel.stringValue = t
            titleLabel.isHidden = t.isEmpty
        }
        if let b = badge {
            if b.isEmpty {
                badgeWrap.isHidden = true
                if badgeWrap.superview != nil { stack.removeArrangedSubview(badgeWrap); badgeWrap.removeFromSuperview() }
            } else {
                badgeLabel.stringValue = b
                badgeWrap.isHidden = false
                if badgeWrap.superview == nil { stack.addArrangedSubview(badgeWrap) }
            }
        }
    }

    override func layout() {
        super.layout()
        bgLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil)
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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func updateAppearance() {
        let activeColor = accentTint ?? theme.accent
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelected || isToggledOn {
            bgLayer.backgroundColor = activeColor.withAlphaComponent(isHovered ? 0.28 : 0.20).cgColor
            borderLayer.strokeColor = activeColor.withAlphaComponent(0.78).cgColor
            iconView.contentTintColor = activeColor
            titleLabel.textColor = theme.textPrimary
            badgeWrap.layer?.backgroundColor = activeColor.withAlphaComponent(0.24).cgColor
            badgeLabel.textColor = theme.accentLight
        } else {
            bgLayer.backgroundColor = (isHovered ? theme.pillHover : theme.pillIdle).cgColor
            borderLayer.strokeColor = (isHovered ? activeColor.withAlphaComponent(0.45) : theme.borderSubtle).cgColor
            iconView.contentTintColor = isHovered ? activeColor : theme.accent.withAlphaComponent(0.85)
            titleLabel.textColor = isHovered ? theme.textPrimary : theme.textMuted
            badgeWrap.layer?.backgroundColor = theme.textPrimary.withAlphaComponent(0.08).cgColor
            badgeLabel.textColor = theme.textMuted
        }
        CATransaction.commit()
    }
}

// MARK: - Selectable Row Pill (Wi-Fi / Bluetooth / AirDrop Items)

final class ItemPillRow: NSView {
    private let theme: BarTheme
    private let bgLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let iconBox = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let badgeWrap = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let rightIconView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isActiveItem = false
    private var customTint: NSColor?
    private var badgeTrailingToRightIcon: NSLayoutConstraint!
    private var badgeTrailingToEdge: NSLayoutConstraint!
    private var textTrailingToBadge: NSLayoutConstraint!
    private var textTrailingToRightIcon: NSLayoutConstraint!
    private var textTrailingToEdge: NSLayoutConstraint!

    var isSelected = false {
        didSet { updateStyle() }
    }
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?

    init(theme: BarTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let r: CGFloat = 10
        bgLayer.cornerRadius = r
        layer?.addSublayer(bgLayer)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.0
        layer?.addSublayer(borderLayer)

        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 8
        addSubview(iconBox)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconBox.addSubview(iconView)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1.5
        addSubview(textStack)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = BarTheme.monoFont(size: 12.0, weight: .semibold)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = false
        titleLabel.lineBreakMode = .byTruncatingTail
        textStack.addArrangedSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = BarTheme.monoFont(size: 10.5, weight: .regular)
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.usesSingleLineMode = false
        subtitleLabel.lineBreakMode = .byTruncatingTail
        textStack.addArrangedSubview(subtitleLabel)

        badgeWrap.translatesAutoresizingMaskIntoConstraints = false
        badgeWrap.wantsLayer = true
        badgeWrap.layer?.cornerRadius = 5
        badgeWrap.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(badgeWrap)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = BarTheme.monoFont(size: 9.5, weight: .bold)
        badgeLabel.alignment = .center
        badgeLabel.maximumNumberOfLines = 1
        badgeLabel.usesSingleLineMode = false
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeWrap.addSubview(badgeLabel)

        rightIconView.translatesAutoresizingMaskIntoConstraints = false
        rightIconView.imageScaling = .scaleProportionallyDown
        addSubview(rightIconView)

        badgeTrailingToRightIcon = badgeWrap.trailingAnchor.constraint(equalTo: rightIconView.leadingAnchor, constant: -7)
        badgeTrailingToEdge = badgeWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
        textTrailingToBadge = textStack.trailingAnchor.constraint(lessThanOrEqualTo: badgeWrap.leadingAnchor, constant: -8)
        textTrailingToRightIcon = textStack.trailingAnchor.constraint(lessThanOrEqualTo: rightIconView.leadingAnchor, constant: -8)
        textTrailingToEdge = textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),

            iconBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 28),
            iconBox.heightAnchor.constraint(equalToConstant: 28),

            iconView.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            textStack.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 10),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textTrailingToBadge,

            rightIconView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            rightIconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            rightIconView.widthAnchor.constraint(equalToConstant: 13),
            rightIconView.heightAnchor.constraint(equalToConstant: 13),

            badgeWrap.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
            badgeTrailingToRightIcon,
            badgeWrap.centerYAnchor.constraint(equalTo: centerYAnchor),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeWrap.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeWrap.trailingAnchor, constant: -7),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeWrap.centerYAnchor),
            badgeLabel.topAnchor.constraint(greaterThanOrEqualTo: badgeWrap.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(lessThanOrEqualTo: badgeWrap.bottomAnchor, constant: -2)
        ])

        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badgeWrap.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { nil }

    func configure(
        symbol: String,
        title: String,
        subtitle: String,
        badge: String?,
        rightSymbol: String?,
        active: Bool,
        tint: NSColor? = nil
    ) {
        self.isActiveItem = active
        self.customTint = tint

        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle

        let hasBadge = (badge != nil && !(badge ?? "").isEmpty)
        if let b = badge, !b.isEmpty {
            badgeLabel.stringValue = b
            badgeWrap.isHidden = false
        } else {
            badgeWrap.isHidden = true
        }

        let hasRightIcon = (rightSymbol != nil)
        if let rs = rightSymbol {
            let rCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            rightIconView.image = NSImage(systemSymbolName: rs, accessibilityDescription: nil)?.withSymbolConfiguration(rCfg)
            rightIconView.isHidden = false
        } else {
            rightIconView.isHidden = true
        }

        NSLayoutConstraint.deactivate([
            badgeTrailingToRightIcon,
            badgeTrailingToEdge,
            textTrailingToBadge,
            textTrailingToRightIcon,
            textTrailingToEdge
        ])

        if hasBadge {
            if hasRightIcon {
                badgeTrailingToRightIcon.isActive = true
            } else {
                badgeTrailingToEdge.isActive = true
            }
            textTrailingToBadge.isActive = true
        } else if hasRightIcon {
            textTrailingToRightIcon.isActive = true
        } else {
            textTrailingToEdge.isActive = true
        }

        updateStyle()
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
        updateStyle()
        onHover?()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateStyle()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func updateStyle() {
        let activeTint = customTint ?? (isActiveItem ? theme.green : theme.accent)
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if isSelected {
            bgLayer.backgroundColor = theme.accent.withAlphaComponent(0.20).cgColor
            borderLayer.strokeColor = theme.accent.withAlphaComponent(0.76).cgColor
        } else if isActiveItem {
            bgLayer.backgroundColor = activeTint.withAlphaComponent(0.11).cgColor
            borderLayer.strokeColor = activeTint.withAlphaComponent(0.45).cgColor
        } else if isHovered {
            bgLayer.backgroundColor = theme.pillHover.cgColor
            borderLayer.strokeColor = theme.accent.withAlphaComponent(0.38).cgColor
        } else {
            bgLayer.backgroundColor = theme.pillIdle.cgColor
            borderLayer.strokeColor = theme.borderSubtle.cgColor
        }

        iconBox.layer?.backgroundColor = (isActiveItem ? activeTint : theme.accent).withAlphaComponent(isActiveItem ? 0.22 : 0.14).cgColor
        iconView.contentTintColor = isActiveItem ? activeTint : theme.accentLight
        titleLabel.textColor = theme.textPrimary
        subtitleLabel.textColor = theme.textMuted
        badgeWrap.layer?.backgroundColor = (isActiveItem ? activeTint : theme.accent).withAlphaComponent(isActiveItem ? 0.22 : 0.14).cgColor
        badgeLabel.textColor = isActiveItem ? activeTint : theme.accentLight
        rightIconView.contentTintColor = isSelected ? theme.accentLight : theme.textMuted

        CATransaction.commit()
    }
}
