import AppKit
import Foundation
import QuartzCore

// MARK: - Theme Loading (Matches SketchyBar & AronaControl)

struct CalendarTheme {
    let bg: NSColor
    let surface: NSColor
    let accent: NSColor
    let accentLight: NSColor
    let text: NSColor
    let isDark: Bool

    var textMuted: NSColor { text.withAlphaComponent(isDark ? 0.56 : 0.60) }
    var pillIdle: NSColor { isDark ? surface.withAlphaComponent(0.55) : text.withAlphaComponent(0.06) }
    var green: NSColor { NSColor(hex: "a3e49b") ?? .systemGreen }
    var orange: NSColor { NSColor(hex: "f5a97f") ?? .systemOrange }
    var red: NSColor { NSColor(hex: "fc5d7c") ?? .systemRed }

    static func load() -> CalendarTheme {
        var bgHex = "121320"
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
            if let v = dict["islandHex"] as? String, !v.isEmpty { bgHex = v }
            if let v = dict["accentHex"] as? String, !v.isEmpty { accentHex = v }
            if let v = dict["textWhiteHex"] as? String, !v.isEmpty { textHex = v }
        }

        let bg = NSColor(hex: bgHex) ?? NSColor(srgbRed: 0.07, green: 0.075, blue: 0.125, alpha: 1)
        let surface = NSColor(hex: surfaceHex) ?? NSColor(srgbRed: 0.14, green: 0.15, blue: 0.255, alpha: 1)
        let accent = NSColor(hex: accentHex) ?? NSColor(srgbRed: 0.627, green: 0.647, blue: 0.89, alpha: 1)
        let accentLight = NSColor(hex: accentLightHex) ?? NSColor(srgbRed: 0.788, green: 0.8, blue: 0.925, alpha: 1)
        let text = NSColor(hex: textHex) ?? .white

        let lum = bg.usingColorSpace(.sRGB).map {
            0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent
        } ?? 0.1

        return CalendarTheme(
            bg: bg,
            surface: surface,
            accent: accent,
            accentLight: accentLight,
            text: text,
            isDark: lum < 0.5
        )
    }

    static func monoFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let name: String
        switch weight {
        case .heavy, .bold: name = "JetBrainsMonoNLNF-Bold"
        case .semibold: name = "JetBrainsMonoNLNF-SemiBold"
        case .medium: name = "JetBrainsMonoNLNF-Medium"
        default: name = "JetBrainsMonoNLNF-Regular"
        }
        if let f = NSFont(name: name, size: size) { return f }
        let alt = name.replacingOccurrences(of: "JetBrainsMonoNLNF", with: "JetBrainsMonoNF")
        if let f = NSFont(name: alt, size: size) { return f }
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }
}

extension NSColor {
    convenience init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

// MARK: - Notes & Reminders Store

struct CalendarNote: Codable, Equatable {
    let id: String
    let dateKey: String // yyyy-MM-dd
    let title: String
    let timeHHMM: String?
    var done: Bool
    var notified: Bool
    let createdAt: TimeInterval
}

final class NotesStore {
    static let configDir = URL(fileURLWithPath: NSHomeDirectory() + "/.config/calendar_popup", isDirectory: true)
    static let notesURL = configDir.appendingPathComponent("notes.json")
    static let lockURL = configDir.appendingPathComponent("notes.lock")
    static let nextDueURL = configDir.appendingPathComponent("next_due.txt")
    static let todayCountURL = configDir.appendingPathComponent("today_count.txt")

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dateTimeFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var notes: [CalendarNote] = []
    private var dayStatusCache: [String: (hasPending: Bool, hasAny: Bool)] = [:]
    private(set) var lastError: String?

    init() {
        load()
    }

    static func key(for date: Date) -> String {
        dayFmt.string(from: date)
    }

    static func normalizeTime(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let parts = trimmed.split(separator: ":").map(String.init)
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              h >= 0 && h <= 23, m >= 0 && m <= 59 else {
            return nil
        }
        return String(format: "%02d:%02d", h, m)
    }

    private func rebuildStatusCache() {
        var map: [String: (Bool, Bool)] = [:]
        for n in notes {
            let cur = map[n.dateKey] ?? (false, false)
            map[n.dateKey] = (cur.0 || !n.done, true)
        }
        dayStatusCache = map
    }

    private static func withFileLock<T>(_ work: () -> T) -> T {
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        if fd >= 0 {
            flock(fd, LOCK_EX)
            defer {
                flock(fd, LOCK_UN)
                close(fd)
            }
            return work()
        }
        return work()
    }

    private func loadUnlocked() -> Bool {
        guard FileManager.default.fileExists(atPath: Self.notesURL.path) else {
            notes = []
            rebuildStatusCache()
            return true
        }
        do {
            let data = try Data(contentsOf: Self.notesURL)
            if data.isEmpty {
                notes = []
                rebuildStatusCache()
                return true
            }
            let decoded = try JSONDecoder().decode([CalendarNote].self, from: data)
            notes = decoded
            lastError = nil
            rebuildStatusCache()
            return true
        } catch {
            lastError = "Failed reading notes.json"
            return false
        }
    }

    func load() {
        Self.withFileLock {
            _ = loadUnlocked()
        }
    }

    @discardableResult
    private func mutateLocked(_ transform: (inout [CalendarNote]) -> Bool) -> Bool {
        return Self.withFileLock {
            guard loadUnlocked() else { return false }
            var working = notes
            let changed = transform(&working)
            if !changed { return true }
            do {
                let data = try JSONEncoder().encode(working)
                try data.write(to: Self.notesURL, options: .atomic)
                notes = working
                rebuildStatusCache()
                syncMetaFiles()
                lastError = nil
                return true
            } catch {
                lastError = "Failed saving notes"
                return false
            }
        }
    }

    func notes(for dateKey: String) -> [CalendarNote] {
        notes.filter { $0.dateKey == dateKey }.sorted {
            if $0.done != $1.done { return !$0.done }
            let t0 = $0.timeHHMM ?? "99:99"
            let t1 = $1.timeHHMM ?? "99:99"
            if t0 != t1 { return t0 < t1 }
            return $0.createdAt < $1.createdAt
        }
    }

    func dayStatus(for dateKey: String) -> (hasPending: Bool, hasAny: Bool) {
        dayStatusCache[dateKey] ?? (false, false)
    }

    func addNote(dateKey: String, title: String, timeHHMM: String?) {
        let note = CalendarNote(
            id: UUID().uuidString,
            dateKey: dateKey,
            title: title,
            timeHHMM: (timeHHMM?.isEmpty == false) ? timeHHMM : nil,
            done: false,
            notified: false,
            createdAt: Date().timeIntervalSince1970
        )
        mutateLocked { arr in
            arr.append(note)
            return true
        }
    }

    func toggleDone(id: String) {
        mutateLocked { arr in
            guard let idx = arr.firstIndex(where: { $0.id == id }) else { return false }
            arr[idx].done.toggle()
            return true
        }
    }

    func delete(id: String) {
        mutateLocked { arr in
            let before = arr.count
            arr.removeAll { $0.id == id }
            return arr.count != before
        }
    }

    func syncMetaFiles() {
        let now = Date()
        var earliestDue: TimeInterval? = nil
        let todayKey = Self.key(for: now)
        var todayPending = 0

        for n in notes {
            if n.dateKey == todayKey && !n.done {
                todayPending += 1
            }
            guard !n.done, !n.notified, let hhmm = n.timeHHMM,
                  let dt = Self.dateTimeFmt.date(from: "\(n.dateKey) \(hhmm)") else { continue }
            let ts = dt.timeIntervalSince1970
            if ts >= now.timeIntervalSince1970 - 86_400 {
                if earliestDue == nil || ts < earliestDue! {
                    earliestDue = ts
                }
            }
        }

        if let due = earliestDue {
            try? "\(Int(due))".write(to: Self.nextDueURL, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: Self.nextDueURL)
        }
        try? "\(todayPending)".write(to: Self.todayCountURL, atomically: true, encoding: .utf8)
    }

    static func checkAndFireDueReminders() {
        let store = NotesStore()
        let now = Date()
        store.mutateLocked { arr in
            var changed = false
            for idx in arr.indices {
                let n = arr[idx]
                guard !n.done, !n.notified, let hhmm = n.timeHHMM,
                      let scheduled = dateTimeFmt.date(from: "\(n.dateKey) \(hhmm)") else { continue }
                let delta = now.timeIntervalSince(scheduled)
                if delta >= 0 && delta <= 86_400 {
                    if fireNotification(title: "Reminder · \(hhmm)", body: n.title) {
                        arr[idx].notified = true
                        changed = true
                    }
                } else if delta > 86_400 {
                    arr[idx].notified = true
                    changed = true
                }
            }
            if !changed { store.syncMetaFiles() }
            return changed
        }
    }

    private static func fireNotification(title: String, body: String) -> Bool {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " ")
        }
        let script = "display notification \"\(esc(body))\" with title \"\(esc(title))\" sound name \"Glass\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }
}

// MARK: - Single-Instance PID Toggle Guard

let pidFilePath = "/tmp/calendar_popup.pid"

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

// MARK: - Calendar Grid Canvas (Top Section)

final class MonthGridView: NSView {
    private let theme: CalendarTheme
    private let store: NotesStore

    private let isoCal: Calendar = {
        var cal = Calendar(identifier: .iso8601)
        cal.firstWeekday = 2
        cal.timeZone = .current
        return cal
    }()

    private var displayMonthStart: Date
    var selectedDate: Date {
        didSet { needsDisplay = true }
    }

    private struct DayCell {
        let day: Int
        let dateKey: String
        let inMonth: Bool
        let isToday: Bool
        let isWeekend: Bool
        let date: Date
    }

    private var cellDays: [DayCell] = []
    private var cellRects: [NSRect] = Array(repeating: .zero, count: 42)
    private var prevRect: NSRect = .zero
    private var nextRect: NSRect = .zero
    private var todayPillRect: NSRect = .zero
    private var titleRect: NSRect = .zero
    private var hoveredCellIndex: Int?
    private var hoveredHeaderControl: Int?
    private var trackingArea: NSTrackingArea?
    private var scrollAccum: CGFloat = 0

    private let weekdayTitles = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
    private static let monthFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "LLLL yyyy"
        return f
    }()

    var onSelectDate: ((Date) -> Void)?

    init(frame: NSRect, theme: CalendarTheme, store: NotesStore) {
        self.theme = theme
        self.store = store
        let now = Date()
        let comps = isoCal.dateComponents([.year, .month], from: now)
        self.displayMonthStart = isoCal.date(from: comps) ?? now
        self.selectedDate = now
        super.init(frame: frame)
        wantsLayer = true
        rebuildMonthGrid()
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func isShowingCurrentMonth() -> Bool {
        let a = isoCal.dateComponents([.year, .month], from: Date())
        let b = isoCal.dateComponents([.year, .month], from: displayMonthStart)
        return a.year == b.year && a.month == b.month
    }

    func shiftMonth(by delta: Int) {
        if let next = isoCal.date(byAdding: .month, value: delta, to: displayMonthStart) {
            displayMonthStart = next
            hoveredCellIndex = nil
            rebuildMonthGrid()
            needsDisplay = true
        }
    }

    func jumpToToday() {
        let now = Date()
        let comps = isoCal.dateComponents([.year, .month], from: now)
        displayMonthStart = isoCal.date(from: comps) ?? now
        selectedDate = now
        hoveredCellIndex = nil
        rebuildMonthGrid()
        needsDisplay = true
        onSelectDate?(now)
    }

    private func rebuildMonthGrid() {
        cellDays.removeAll(keepingCapacity: true)
        let weekday = isoCal.component(.weekday, from: displayMonthStart)
        let leadingDays = (weekday + 5) % 7
        guard let gridStart = isoCal.date(byAdding: .day, value: -leadingDays, to: displayMonthStart) else { return }

        let targetYear = isoCal.component(.year, from: displayMonthStart)
        let targetMonth = isoCal.component(.month, from: displayMonthStart)
        let today = Date()

        for offset in 0..<42 {
            guard let date = isoCal.date(byAdding: .day, value: offset, to: gridStart) else { continue }
            let y = isoCal.component(.year, from: date)
            let m = isoCal.component(.month, from: date)
            let d = isoCal.component(.day, from: date)
            let wd = isoCal.component(.weekday, from: date)
            cellDays.append(DayCell(
                day: d,
                dateKey: NotesStore.key(for: date),
                inMonth: (y == targetYear && m == targetMonth),
                isToday: isoCal.isDate(date, inSameDayAs: today),
                isWeekend: (wd == 1 || wd == 7),
                date: date
            ))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let w = bounds.width
        let h = bounds.height
        let padX: CGFloat = 14
        let padTop: CGFloat = 12
        let btnSize: CGFloat = 22
        let headerY = h - padTop - btnSize

        nextRect = NSRect(x: w - padX - btnSize, y: headerY, width: btnSize, height: btnSize)
        prevRect = NSRect(x: nextRect.minX - 4 - btnSize, y: headerY, width: btnSize, height: btnSize)

        let showToday = !isShowingCurrentMonth() || !isoCal.isDateInToday(selectedDate)
        todayPillRect = showToday ? NSRect(x: prevRect.minX - 46, y: headerY + 2, width: 40, height: 18) : .zero
        let titleMaxW = (showToday ? todayPillRect.minX : prevRect.minX) - padX - 4
        titleRect = NSRect(x: padX, y: headerY, width: max(80, titleMaxW), height: btnSize)

        let monthTitle = Self.monthFmt.string(from: displayMonthStart)
        drawText(
            monthTitle,
            in: titleRect,
            font: CalendarTheme.monoFont(size: 12.5, weight: .bold),
            color: hoveredHeaderControl == 0 ? theme.accent : theme.text.withAlphaComponent(0.96),
            alignment: .left
        )

        if showToday {
            let p = NSBezierPath(roundedRect: todayPillRect, xRadius: 5, yRadius: 5)
            theme.accent.withAlphaComponent(hoveredHeaderControl == 3 ? 0.28 : 0.16).setFill()
            p.fill()
            drawText("Today", in: todayPillRect, font: CalendarTheme.monoFont(size: 9.5, weight: .bold), color: theme.accent)
        }

        drawArrowButton(rect: prevRect, symbol: "‹", hovered: hoveredHeaderControl == 1)
        drawArrowButton(rect: nextRect, symbol: "›", hovered: hoveredHeaderControl == 2)

        let divY = headerY - 8
        let div = NSBezierPath()
        div.move(to: NSPoint(x: padX, y: divY))
        div.line(to: NSPoint(x: w - padX, y: divY))
        theme.accent.withAlphaComponent(0.18).setStroke()
        div.lineWidth = 1.0
        div.stroke()

        let gridW = w - padX * 2
        let colW = gridW / 7.0
        let weekRowH: CGFloat = 17
        let weekRowY = divY - 5 - weekRowH

        for col in 0..<7 {
            let r = NSRect(x: padX + CGFloat(col) * colW, y: weekRowY, width: colW, height: weekRowH)
            let color = col >= 5 ? theme.accent.withAlphaComponent(0.68) : theme.textMuted
            drawText(weekdayTitles[col], in: r, font: CalendarTheme.monoFont(size: 9.5, weight: .semibold), color: color)
        }

        let gridTop = weekRowY - 3
        let gridBottom: CGFloat = 6
        let rowH = (gridTop - gridBottom) / 6.0

        for idx in 0..<min(42, cellDays.count) {
            let row = idx / 7
            let col = idx % 7
            let cellRect = NSRect(
                x: padX + CGFloat(col) * colW,
                y: gridTop - CGFloat(row + 1) * rowH,
                width: colW,
                height: rowH
            )
            cellRects[idx] = cellRect

            let item = cellDays[idx]
            let isSelected = isoCal.isDate(item.date, inSameDayAs: selectedDate)
            let pillSize = min(colW - 3, rowH - 2)
            let pillRect = NSRect(
                x: cellRect.midX - pillSize / 2.0,
                y: cellRect.midY - pillSize / 2.0,
                width: pillSize,
                height: pillSize
            )

            if item.isToday {
                let p = NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7)
                theme.accent.setFill()
                p.fill()
                if isSelected {
                    theme.accentLight.setStroke()
                    p.lineWidth = 1.5
                    p.stroke()
                }
            } else if isSelected {
                let p = NSBezierPath(roundedRect: pillRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
                theme.accent.withAlphaComponent(0.22).setFill()
                p.fill()
                theme.accent.withAlphaComponent(0.85).setStroke()
                p.lineWidth = 1.2
                p.stroke()
            } else if hoveredCellIndex == idx {
                let p = NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7)
                theme.accent.withAlphaComponent(0.14).setFill()
                p.fill()
            }

            let textColor: NSColor
            if item.isToday {
                textColor = theme.bg
            } else if isSelected {
                textColor = theme.text
            } else if !item.inMonth {
                textColor = theme.text.withAlphaComponent(0.20)
            } else if item.isWeekend {
                textColor = theme.accent.withAlphaComponent(0.86)
            } else {
                textColor = theme.text.withAlphaComponent(0.92)
            }

            let noteInfo = store.dayStatus(for: item.dateKey)
            let textRect = noteInfo.hasAny ? pillRect.offsetBy(dx: 0, dy: 2.0) : pillRect
            drawText(
                "\(item.day)",
                in: textRect,
                font: CalendarTheme.monoFont(size: 11.0, weight: (item.isToday || isSelected) ? .bold : (item.inMonth ? .semibold : .regular)),
                color: textColor
            )

            if noteInfo.hasAny {
                let dotSize: CGFloat = 3.5
                let dotRect = NSRect(x: pillRect.midX - dotSize / 2.0, y: pillRect.minY + 2.5, width: dotSize, height: dotSize)
                let dotPath = NSBezierPath(ovalIn: dotRect)
                let dotColor: NSColor
                if item.isToday {
                    dotColor = theme.bg.withAlphaComponent(noteInfo.hasPending ? 0.90 : 0.45)
                } else {
                    dotColor = noteInfo.hasPending ? theme.accent : theme.textMuted.withAlphaComponent(0.5)
                }
                dotColor.setFill()
                dotPath.fill()
            }
        }
    }

    private func drawArrowButton(rect: NSRect, symbol: String, hovered: Bool) {
        let p = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        (hovered ? theme.accent.withAlphaComponent(0.22) : theme.pillIdle).setFill()
        p.fill()
        drawText(
            symbol,
            in: rect.offsetBy(dx: 0, dy: 0.5),
            font: CalendarTheme.monoFont(size: 13.5, weight: .bold),
            color: hovered ? theme.accent : theme.textMuted
        )
    }

    private func drawText(_ str: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .center) {
        let para = NSMutableParagraphStyle()
        para.alignment = alignment
        let attr = NSAttributedString(string: str, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
        let size = attr.size()
        let drawRect = NSRect(x: rect.minX, y: rect.midY - size.height / 2.0, width: rect.width, height: size.height)
        attr.draw(in: drawRect)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        var hdr: Int? = nil
        if prevRect.contains(pt) { hdr = 1 }
        else if nextRect.contains(pt) { hdr = 2 }
        else if todayPillRect != .zero && todayPillRect.contains(pt) { hdr = 3 }
        else if titleRect.contains(pt) { hdr = 0 }

        var cell: Int? = nil
        if hdr == nil {
            for (idx, r) in cellRects.enumerated() where r.contains(pt) {
                cell = idx
                break
            }
        }
        if hdr != hoveredHeaderControl || cell != hoveredCellIndex {
            hoveredHeaderControl = hdr
            hoveredCellIndex = cell
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredHeaderControl != nil || hoveredCellIndex != nil {
            hoveredHeaderControl = nil
            hoveredCellIndex = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if prevRect.contains(pt) { shiftMonth(by: -1); return }
        if nextRect.contains(pt) { shiftMonth(by: 1); return }
        if (todayPillRect != .zero && todayPillRect.contains(pt)) || titleRect.contains(pt) { jumpToToday(); return }

        for (idx, r) in cellRects.enumerated() where r.contains(pt) && idx < cellDays.count {
            let item = cellDays[idx]
            selectedDate = item.date
            if !item.inMonth {
                let comps = isoCal.dateComponents([.year, .month], from: item.date)
                if let monthStart = isoCal.date(from: comps) {
                    displayMonthStart = monthStart
                    rebuildMonthGrid()
                }
            }
            needsDisplay = true
            onSelectDate?(item.date)
            return
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        scrollAccum += delta
        let thresh: CGFloat = event.hasPreciseScrollingDeltas ? 28.0 : 1.0
        if scrollAccum <= -thresh { scrollAccum = 0; shiftMonth(by: 1) }
        else if scrollAccum >= thresh { scrollAccum = 0; shiftMonth(by: -1) }
    }
}

// MARK: - Note Pill Row

final class FlippedDocView: NSView {
    override var isFlipped: Bool { true }
}

final class NotePillRow: NSView {
    private let theme: CalendarTheme
    private let note: CalendarNote
    private let bgLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let checkBtn = NSButton()
    private let titleField = NSTextField(labelWithString: "")
    private let timeBadge = NSTextField(labelWithString: "")
    private let delBtn = NSButton()
    private var trackingArea: NSTrackingArea?
    private var hovered = false

    var onToggle: (() -> Void)?
    var onDelete: (() -> Void)?

    init(note: CalendarNote, theme: CalendarTheme) {
        self.note = note
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        bgLayer.cornerRadius = 8
        layer?.addSublayer(bgLayer)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.0
        layer?.addSublayer(borderLayer)

        checkBtn.translatesAutoresizingMaskIntoConstraints = false
        checkBtn.isBordered = false
        let sym = note.done ? "checkmark.circle.fill" : "circle"
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        checkBtn.image = NSImage(systemSymbolName: sym, accessibilityDescription: "Toggle")?.withSymbolConfiguration(cfg)
        checkBtn.contentTintColor = note.done ? theme.green : theme.accent
        checkBtn.target = self
        checkBtn.action = #selector(didTapCheck)
        addSubview(checkBtn)

        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.font = CalendarTheme.monoFont(size: 11.0, weight: note.done ? .regular : .medium)
        titleField.maximumNumberOfLines = 1
        titleField.usesSingleLineMode = false
        titleField.lineBreakMode = .byTruncatingTail
        if note.done {
            titleField.attributedStringValue = NSAttributedString(
                string: note.title,
                attributes: [
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: theme.textMuted,
                    .font: CalendarTheme.monoFont(size: 11.0, weight: .regular)
                ]
            )
        } else {
            titleField.stringValue = note.title
            titleField.textColor = theme.text
        }
        addSubview(titleField)

        timeBadge.translatesAutoresizingMaskIntoConstraints = false
        timeBadge.font = CalendarTheme.monoFont(size: 9.5, weight: .bold)
        timeBadge.alignment = .center
        timeBadge.wantsLayer = true
        timeBadge.layer?.cornerRadius = 4
        if let hhmm = note.timeHHMM {
            timeBadge.stringValue = hhmm
            timeBadge.textColor = note.done ? theme.textMuted : (note.notified ? theme.green : theme.accentLight)
            timeBadge.layer?.backgroundColor = (note.done ? theme.text.withAlphaComponent(0.06) : theme.accent.withAlphaComponent(0.20)).cgColor
        } else {
            timeBadge.isHidden = true
        }
        addSubview(timeBadge)

        delBtn.translatesAutoresizingMaskIntoConstraints = false
        delBtn.isBordered = false
        let dCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        delBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Delete")?.withSymbolConfiguration(dCfg)
        delBtn.contentTintColor = theme.textMuted
        delBtn.isHidden = true
        delBtn.target = self
        delBtn.action = #selector(didTapDelete)
        addSubview(delBtn)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),

            checkBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            checkBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkBtn.widthAnchor.constraint(equalToConstant: 18),
            checkBtn.heightAnchor.constraint(equalToConstant: 18),

            titleField.leadingAnchor.constraint(equalTo: checkBtn.trailingAnchor, constant: 6),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: timeBadge.isHidden ? delBtn.leadingAnchor : timeBadge.leadingAnchor, constant: -5),

            delBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            delBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            delBtn.widthAnchor.constraint(equalToConstant: 16),
            delBtn.heightAnchor.constraint(equalToConstant: 16),

            timeBadge.trailingAnchor.constraint(equalTo: delBtn.leadingAnchor, constant: -4),
            timeBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            timeBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 38)
        ])

        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        renderBg()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func didTapCheck() { onToggle?() }
    @objc private func didTapDelete() { onDelete?() }

    override func layout() {
        super.layout()
        bgLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 8, cornerHeight: 8, transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        delBtn.isHidden = false
        delBtn.contentTintColor = theme.red.withAlphaComponent(0.9)
        renderBg()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        delBtn.isHidden = true
        renderBg()
    }

    private func renderBg() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bgLayer.backgroundColor = (hovered ? theme.accent.withAlphaComponent(0.14) : theme.pillIdle).cgColor
        borderLayer.strokeColor = (hovered ? theme.accent.withAlphaComponent(0.45) : theme.accent.withAlphaComponent(0.20)).cgColor
        CATransaction.commit()
    }
}

// MARK: - Complete Calendar + Notes Controller View

final class CalendarContainerView: NSView, NSTextFieldDelegate {
    private let theme = CalendarTheme.load()
    private let store = NotesStore()

    private let effectView = NSVisualEffectView()
    private let overlayView = NSView()
    private let tintLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    private let gridView: MonthGridView
    private let divider = NSView()
    private let dayHeaderLabel = NSTextField(labelWithString: "")
    private let countPill = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let notesDoc = FlippedDocView()
    private let notesStack = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "No notes or reminders for this day")

    private let addWrap = NSView()
    private let noteInput = NSTextField()
    private let timeBox = NSView()
    private let timeInput = NSTextField()
    private let addBtn = NSButton()

    private var currentKey: String
    var onRequestClose: (() -> Void)?

    override init(frame: NSRect) {
        self.gridView = MonthGridView(frame: .zero, theme: theme, store: store)
        self.currentKey = NotesStore.key(for: Date())
        super.init(frame: frame)
        wantsLayer = true
        setupUI()
        refreshNotesUI()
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

        tintLayer.backgroundColor = theme.bg.withAlphaComponent(0.90).cgColor
        tintLayer.cornerRadius = radius
        overlayView.layer?.addSublayer(tintLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = theme.accent.withAlphaComponent(0.38).cgColor
        borderLayer.lineWidth = 1.0
        overlayView.layer?.addSublayer(borderLayer)

        gridView.translatesAutoresizingMaskIntoConstraints = false
        gridView.onSelectDate = { [weak self] date in
            self?.currentKey = NotesStore.key(for: date)
            self?.refreshNotesUI()
        }
        addSubview(gridView)

        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = theme.accent.withAlphaComponent(0.22).cgColor
        addSubview(divider)

        dayHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        dayHeaderLabel.font = CalendarTheme.monoFont(size: 11.0, weight: .bold)
        dayHeaderLabel.textColor = theme.text
        addSubview(dayHeaderLabel)

        countPill.translatesAutoresizingMaskIntoConstraints = false
        countPill.font = CalendarTheme.monoFont(size: 9.5, weight: .bold)
        countPill.textColor = theme.accentLight
        countPill.alignment = .center
        countPill.wantsLayer = true
        countPill.layer?.cornerRadius = 5
        countPill.layer?.backgroundColor = theme.accent.withAlphaComponent(0.18).cgColor
        addSubview(countPill)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        addSubview(scrollView)

        notesDoc.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = notesDoc

        notesStack.translatesAutoresizingMaskIntoConstraints = false
        notesStack.orientation = .vertical
        notesStack.alignment = .leading
        notesStack.spacing = 4
        notesDoc.addSubview(notesStack)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = CalendarTheme.monoFont(size: 10.0, weight: .regular)
        emptyLabel.textColor = theme.textMuted
        emptyLabel.alignment = .center
        addSubview(emptyLabel)

        addWrap.translatesAutoresizingMaskIntoConstraints = false
        addWrap.wantsLayer = true
        addWrap.layer?.cornerRadius = 9
        addWrap.layer?.backgroundColor = theme.surface.withAlphaComponent(0.58).cgColor
        addWrap.layer?.borderWidth = 1.0
        addWrap.layer?.borderColor = theme.accent.withAlphaComponent(0.32).cgColor
        addSubview(addWrap)

        noteInput.translatesAutoresizingMaskIntoConstraints = false
        noteInput.isBordered = false
        noteInput.drawsBackground = false
        noteInput.focusRingType = .none
        noteInput.font = CalendarTheme.monoFont(size: 11.0, weight: .regular)
        noteInput.textColor = theme.text
        noteInput.placeholderAttributedString = NSAttributedString(
            string: "Add note / reminder...",
            attributes: [.foregroundColor: theme.textMuted, .font: CalendarTheme.monoFont(size: 10.5)]
        )
        noteInput.delegate = self
        addWrap.addSubview(noteInput)

        timeBox.translatesAutoresizingMaskIntoConstraints = false
        timeBox.wantsLayer = true
        timeBox.layer?.cornerRadius = 6
        timeBox.layer?.backgroundColor = theme.bg.withAlphaComponent(0.55).cgColor
        addWrap.addSubview(timeBox)

        timeInput.translatesAutoresizingMaskIntoConstraints = false
        timeInput.isBordered = false
        timeInput.drawsBackground = false
        timeInput.focusRingType = .none
        timeInput.alignment = .center
        timeInput.font = CalendarTheme.monoFont(size: 10.0, weight: .semibold)
        timeInput.textColor = theme.accentLight
        timeInput.placeholderAttributedString = NSAttributedString(
            string: "HH:MM",
            attributes: [.foregroundColor: theme.textMuted.withAlphaComponent(0.65), .font: CalendarTheme.monoFont(size: 10.0, weight: .semibold)]
        )
        timeInput.delegate = self
        timeBox.addSubview(timeInput)

        addBtn.translatesAutoresizingMaskIntoConstraints = false
        addBtn.isBordered = false
        addBtn.wantsLayer = true
        addBtn.layer?.cornerRadius = 6
        addBtn.layer?.backgroundColor = theme.accent.withAlphaComponent(0.25).cgColor
        let pCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        addBtn.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add")?.withSymbolConfiguration(pCfg)
        addBtn.contentTintColor = theme.accentLight
        addBtn.target = self
        addBtn.action = #selector(submitNewNote)
        addWrap.addSubview(addBtn)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: bottomAnchor),

            gridView.leadingAnchor.constraint(equalTo: leadingAnchor),
            gridView.trailingAnchor.constraint(equalTo: trailingAnchor),
            gridView.topAnchor.constraint(equalTo: topAnchor),
            gridView.heightAnchor.constraint(equalToConstant: 230),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            divider.topAnchor.constraint(equalTo: gridView.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            dayHeaderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            dayHeaderLabel.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 8),

            countPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            countPill.centerYAnchor.constraint(equalTo: dayHeaderLabel.centerYAnchor),
            countPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: dayHeaderLabel.bottomAnchor, constant: 7),
            scrollView.bottomAnchor.constraint(equalTo: addWrap.topAnchor, constant: -8),

            notesDoc.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            notesStack.leadingAnchor.constraint(equalTo: notesDoc.leadingAnchor),
            notesStack.trailingAnchor.constraint(equalTo: notesDoc.trailingAnchor),
            notesStack.topAnchor.constraint(equalTo: notesDoc.topAnchor),
            notesStack.bottomAnchor.constraint(equalTo: notesDoc.bottomAnchor, constant: -2),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            addWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            addWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            addWrap.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            addWrap.heightAnchor.constraint(equalToConstant: 32),

            addBtn.trailingAnchor.constraint(equalTo: addWrap.trailingAnchor, constant: -5),
            addBtn.centerYAnchor.constraint(equalTo: addWrap.centerYAnchor),
            addBtn.widthAnchor.constraint(equalToConstant: 22),
            addBtn.heightAnchor.constraint(equalToConstant: 22),

            timeBox.trailingAnchor.constraint(equalTo: addBtn.leadingAnchor, constant: -5),
            timeBox.centerYAnchor.constraint(equalTo: addWrap.centerYAnchor),
            timeBox.widthAnchor.constraint(equalToConstant: 50),
            timeBox.heightAnchor.constraint(equalToConstant: 22),

            timeInput.leadingAnchor.constraint(equalTo: timeBox.leadingAnchor, constant: 2),
            timeInput.trailingAnchor.constraint(equalTo: timeBox.trailingAnchor, constant: -2),
            timeInput.centerYAnchor.constraint(equalTo: timeBox.centerYAnchor),

            noteInput.leadingAnchor.constraint(equalTo: addWrap.leadingAnchor, constant: 9),
            noteInput.trailingAnchor.constraint(equalTo: timeBox.leadingAnchor, constant: -6),
            noteInput.centerYAnchor.constraint(equalTo: addWrap.centerYAnchor)
        ])
    }

    override func layout() {
        super.layout()
        tintLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    private func refreshNotesUI() {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "EEE, d MMM"
        dayHeaderLabel.stringValue = fmt.string(from: gridView.selectedDate)

        let items = store.notes(for: currentKey)
        let pending = items.filter { !$0.done }.count
        countPill.stringValue = items.isEmpty ? " 0 " : " \(pending)/\(items.count) "

        for v in notesStack.arrangedSubviews {
            notesStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        emptyLabel.isHidden = !items.isEmpty

        for note in items {
            let row = NotePillRow(note: note, theme: theme)
            row.onToggle = { [weak self] in
                self?.store.toggleDone(id: note.id)
                self?.gridView.needsDisplay = true
                self?.refreshNotesUI()
                Self.triggerCalendarRefresh()
            }
            row.onDelete = { [weak self] in
                self?.store.delete(id: note.id)
                self?.gridView.needsDisplay = true
                self?.refreshNotesUI()
                Self.triggerCalendarRefresh()
            }
            notesStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: notesStack.widthAnchor).isActive = true
        }
    }

    @objc private func submitNewNote() {
        let text = noteInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            window?.makeFirstResponder(noteInput)
            return
        }
        guard let normTime = NotesStore.normalizeTime(timeInput.stringValue) else {
            timeInput.textColor = theme.orange
            window?.makeFirstResponder(timeInput)
            return
        }
        timeInput.textColor = theme.accentLight
        store.addNote(dateKey: currentKey, title: text, timeHHMM: normTime)
        noteInput.stringValue = ""
        timeInput.stringValue = ""
        gridView.needsDisplay = true
        refreshNotesUI()
        Self.triggerCalendarRefresh()
    }

    private static func triggerCalendarRefresh() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/sketchybar")
        p.arguments = ["--trigger", "calendar_notes_change"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    // MARK: - NSTextFieldDelegate & Keyboard

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:))
            || commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            submitNewNote()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onRequestClose?()
            return true
        }
        return false
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onRequestClose?()
        case 123: gridView.shiftMonth(by: -1)
        case 124: gridView.shiftMonth(by: 1)
        case 49: gridView.jumpToToday()
        default:
            let ch = (event.charactersIgnoringModifiers ?? "").lowercased()
            if ch == "q" { onRequestClose?() }
            else if ch == "n" { window?.makeFirstResponder(noteInput) }
            else if ch == "t" { gridView.jumpToToday() }
        }
    }
}

// MARK: - AppDelegate

final class CalendarWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: CalendarWindow!
    private var container: CalendarContainerView!
    private var sig1Source: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?
    private var globalMouseMonitor: Any?
    private var isClosing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGUSR1, SIG_IGN)
        let s1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        s1.setEventHandler { [weak self] in self?.closeAndExit() }
        s1.resume()
        sig1Source = s1

        signal(SIGTERM, SIG_IGN)
        let st = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        st.setEventHandler { [weak self] in self?.closeAndExit() }
        st.resume()
        sigTermSource = st

        writePidFile()

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]

        let width: CGFloat = 296
        let height: CGFloat = 446
        let x = screen.frame.maxX - width - 12
        let y = screen.frame.maxY - 45 - height

        window = CalendarWindow(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: CalendarTheme.load().isDark ? .darkAqua : .aqua)
        window.hasShadow = true
        window.level = .statusBar + 5
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.alphaValue = 0.90

        container = CalendarContainerView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.onRequestClose = { [weak self] in self?.closeAndExit() }
        window.contentView = container

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(container)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1.0
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, !self.isClosing else { return }
            let loc = NSEvent.mouseLocation
            if self.window.frame.contains(loc) { return }
            let calHitRect = NSRect(x: screen.frame.maxX - 180, y: screen.frame.maxY - 46, width: 180, height: 46)
            if calHitRect.contains(loc) { return }
            self.closeAndExit()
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
            ctx.duration = 0.08
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0.0
        }, completionHandler: {
            cleanupPidFile()
            NSApp.terminate(nil)
        })
    }
}

// MARK: - Entrypoint

if CommandLine.arguments.contains("--check-due") {
    NotesStore.checkAndFireDueReminders()
    exit(0)
}

if toggleExistingInstanceIfRunning() {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
