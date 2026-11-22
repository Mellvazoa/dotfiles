import AppKit
import QuartzCore

// MARK: - Metric Chip Cell (Pill Card for telemetry grid)

final class MetricChipView: NSView {
    private let theme: BarTheme
    private let stack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")

    init(theme: BarTheme, title: String, value: String, valueColor: NSColor? = nil) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 9
        layer?.backgroundColor = theme.pillIdle.cgColor
        layer?.borderWidth = 1.0
        layer?.borderColor = theme.borderSubtle.cgColor

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        addSubview(stack)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = BarTheme.monoFont(size: 9.0, weight: .semibold)
        titleLabel.textColor = theme.textMuted
        titleLabel.stringValue = title
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = false
        titleLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(titleLabel)

        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = BarTheme.monoFont(size: 13.0, weight: .bold)
        valueLabel.textColor = valueColor ?? theme.textPrimary
        valueLabel.stringValue = value
        valueLabel.maximumNumberOfLines = 1
        valueLabel.usesSingleLineMode = false
        valueLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(valueLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 46),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(value: String, color: NSColor? = nil) {
        valueLabel.stringValue = value
        if let c = color { valueLabel.textColor = c }
    }
}

// MARK: - Progress / Core Meter Bar Row

final class MeterBarRow: NSView {
    private let theme: BarTheme
    private let leftLabel = NSTextField(labelWithString: "")
    private let trackView = NSView()
    private let fillView = NSView()
    private let rightLabel = NSTextField(labelWithString: "")
    private var fillWidthConstraint: NSLayoutConstraint?
    private var fraction: CGFloat = 0

    init(theme: BarTheme, labelWidth: CGFloat = 46) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 7
        layer?.backgroundColor = theme.pillIdle.cgColor
        layer?.borderWidth = 1.0
        layer?.borderColor = theme.borderSubtle.cgColor

        leftLabel.translatesAutoresizingMaskIntoConstraints = false
        leftLabel.font = BarTheme.monoFont(size: 10.5, weight: .semibold)
        leftLabel.textColor = theme.textPrimary
        leftLabel.maximumNumberOfLines = 1
        leftLabel.usesSingleLineMode = false
        leftLabel.lineBreakMode = .byTruncatingTail
        addSubview(leftLabel)

        trackView.translatesAutoresizingMaskIntoConstraints = false
        trackView.wantsLayer = true
        trackView.layer?.cornerRadius = 3
        trackView.layer?.backgroundColor = theme.textPrimary.withAlphaComponent(0.08).cgColor
        addSubview(trackView)

        fillView.translatesAutoresizingMaskIntoConstraints = false
        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = 3
        trackView.addSubview(fillView)

        rightLabel.translatesAutoresizingMaskIntoConstraints = false
        rightLabel.font = BarTheme.monoFont(size: 10.0, weight: .bold)
        rightLabel.alignment = .right
        addSubview(rightLabel)

        let fw = fillView.widthAnchor.constraint(equalToConstant: 0)
        fillWidthConstraint = fw

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),

            leftLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            leftLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            leftLabel.widthAnchor.constraint(equalToConstant: labelWidth),

            rightLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            rightLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            rightLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),

            trackView.leadingAnchor.constraint(equalTo: leftLabel.trailingAnchor, constant: 12),
            trackView.trailingAnchor.constraint(equalTo: rightLabel.leadingAnchor, constant: -8),
            trackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            trackView.heightAnchor.constraint(equalToConstant: 6),

            fillView.leadingAnchor.constraint(equalTo: trackView.leadingAnchor),
            fillView.topAnchor.constraint(equalTo: trackView.topAnchor),
            fillView.bottomAnchor.constraint(equalTo: trackView.bottomAnchor),
            fw
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(left: String, right: String, fraction: Double, color: NSColor) {
        leftLabel.stringValue = left
        rightLabel.stringValue = right
        rightLabel.textColor = color
        fillView.layer?.backgroundColor = color.cgColor
        self.fraction = CGFloat(max(0.0, min(1.0, fraction)))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = trackView.bounds.width
        if w > 0 {
            fillWidthConstraint?.constant = max(fraction > 0.01 ? 4 : 0, w * fraction)
        }
    }
}

// MARK: - Interactive Draggable Volume Slider Pill

final class BarSliderControl: NSView {
    private let theme: BarTheme
    private let trackWrap = NSView()
    private let fillView = NSView()
    private let valueLabel = NSTextField(labelWithString: "0%")
    private var fillWidthConstraint: NSLayoutConstraint?

    var value: Int = 0 {
        didSet {
            valueLabel.stringValue = "\(value)%"
            needsLayout = true
        }
    }
    var onChange: ((Int, Bool) -> Void)? // (pct, isCommit)

    init(theme: BarTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        layer?.cornerRadius = 10
        layer?.backgroundColor = theme.pillIdle.cgColor
        layer?.borderWidth = 1.0
        layer?.borderColor = theme.borderSubtle.cgColor

        trackWrap.translatesAutoresizingMaskIntoConstraints = false
        trackWrap.wantsLayer = true
        trackWrap.layer?.cornerRadius = 5
        trackWrap.layer?.backgroundColor = theme.textPrimary.withAlphaComponent(0.10).cgColor
        addSubview(trackWrap)

        fillView.translatesAutoresizingMaskIntoConstraints = false
        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = 5
        fillView.layer?.backgroundColor = theme.accent.cgColor
        trackWrap.addSubview(fillView)

        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = BarTheme.monoFont(size: 11.5, weight: .bold)
        valueLabel.textColor = theme.textPrimary
        valueLabel.alignment = .right
        addSubview(valueLabel)

        let fw = fillView.widthAnchor.constraint(equalToConstant: 0)
        fillWidthConstraint = fw

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),

            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            valueLabel.widthAnchor.constraint(equalToConstant: 42),

            trackWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            trackWrap.trailingAnchor.constraint(equalTo: valueLabel.leadingAnchor, constant: -10),
            trackWrap.centerYAnchor.constraint(equalTo: centerYAnchor),
            trackWrap.heightAnchor.constraint(equalToConstant: 10),

            fillView.leadingAnchor.constraint(equalTo: trackWrap.leadingAnchor),
            fillView.topAnchor.constraint(equalTo: trackWrap.topAnchor),
            fillView.bottomAnchor.constraint(equalTo: trackWrap.bottomAnchor),
            fw
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = trackWrap.bounds.width
        if w > 0 {
            fillWidthConstraint?.constant = w * (CGFloat(value) / 100.0)
        }
    }

    private func pct(for event: NSEvent) -> Int {
        let pt = trackWrap.convert(event.locationInWindow, from: nil)
        let w = max(1.0, trackWrap.bounds.width)
        let ratio = max(0.0, min(1.0, pt.x / w))
        return Int((ratio * 100.0).rounded())
    }

    override func mouseDown(with event: NSEvent) {
        value = pct(for: event)
        onChange?(value, true)
    }

    override func mouseDragged(with event: NSEvent) {
        let next = pct(for: event)
        if abs(next - value) >= 2 || next == 0 || next == 100 {
            value = next
            onChange?(value, false)
        }
    }

    override func mouseUp(with event: NSEvent) {
        value = pct(for: event)
        onChange?(value, true)
    }
}
