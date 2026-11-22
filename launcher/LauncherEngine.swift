import AppKit
import Foundation

enum LaunchItemKind: String, Codable {
    case app
    case folder
    case calc
}

struct LaunchEntry: Codable, Equatable {
    let name: String
    let subtitle: String
    let path: String
    let kind: LaunchItemKind
    let priorityRank: Int
}

final class LauncherIndex {
    private let cacheURL: URL
    private let priorityHints = [
        "Zen", "Brave Browser", "Telegram", "Dorion", "Antigravity IDE", "kitty", "Finder"
    ]

    // Static RU QWERTY -> EN QWERTY map so users can type app names without switching layout
    private static let ruToEn: [Character: Character] = [
        "й": "q", "ц": "w", "у": "e", "к": "r", "е": "t", "н": "y", "г": "u", "ш": "i", "щ": "o", "з": "p",
        "х": "[", "ъ": "]", "ф": "a", "ы": "s", "в": "d", "а": "f", "п": "g", "р": "h", "о": "j", "л": "k",
        "д": "l", "ж": ";", "э": "'", "я": "z", "ч": "x", "с": "c", "м": "v", "и": "b", "т": "n", "ь": "m",
        "б": ",", "ю": "."
    ]

    init() {
        let cacheDir = URL(fileURLWithPath: NSHomeDirectory() + "/.cache/waybar", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.cacheURL = cacheDir.appendingPathComponent("launcher_index.json")
    }

    func loadCached() -> [LaunchEntry] {
        guard let data = try? Data(contentsOf: cacheURL),
              let entries = try? JSONDecoder().decode([LaunchEntry].self, from: data),
              !entries.isEmpty else {
            return buildEntriesFast()
        }
        return entries
    }

    func refreshInBackground(completion: @escaping ([LaunchEntry]) -> Void) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let fresh = self.buildEntriesFast()
            if let data = try? JSONEncoder().encode(fresh) {
                try? data.write(to: self.cacheURL, options: .atomic)
            }
            DispatchQueue.main.async {
                completion(fresh)
            }
        }
    }

    func pinnedEntries(from all: [LaunchEntry]) -> [LaunchEntry] {
        var result: [LaunchEntry] = []
        var usedPaths = Set<String>()
        for hint in priorityHints {
            if let hit = all.first(where: {
                $0.kind == .app && $0.name.localizedCaseInsensitiveContains(hint) && !usedPaths.contains($0.path)
            }) {
                result.append(hit)
                usedPaths.insert(hit.path)
            }
            if result.count >= 6 { break }
        }
        return result
    }

    func search(_ query: String, in entries: [LaunchEntry]) -> [LaunchEntry] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            return entries
        }

        var results: [(score: Int, entry: LaunchEntry)] = []

        // Fast safe inline calculator (no NSExpression crashes)
        let calcInput = raw.hasPrefix("=") ? String(raw.dropFirst()).trimmingCharacters(in: .whitespaces) : raw
        if let valStr = SafeMathParser.evaluateToString(calcInput) {
            let calcEntry = LaunchEntry(
                name: "= \(valStr)",
                subtitle: "Press Enter to copy result (\(calcInput))",
                path: valStr,
                kind: .calc,
                priorityRank: 100
            )
            results.append((10_000, calcEntry))
        }

        let qNorm = raw.lowercased()
        let qEn = Self.translitRuToEn(qNorm)
        let queries = (qEn == qNorm) ? [qNorm] : [qNorm, qEn]

        for entry in entries {
            let meta = metaFor(entry)
            var bestScore = 0
            for q in queries {
                let s = matchScore(query: q, meta: meta, priorityRank: entry.priorityRank, kind: entry.kind)
                if s > bestScore { bestScore = s }
            }
            if bestScore > 0 {
                results.append((bestScore, entry))
            }
        }

        results.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.entry.priorityRank != $1.entry.priorityRank { return $0.entry.priorityRank > $1.entry.priorityRank }
            return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
        }
        return results.map(\.entry)
    }

    private func buildEntriesFast() -> [LaunchEntry] {
        let fm = FileManager.default
        let appDirs = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            NSHomeDirectory() + "/Applications",
            "/System/Library/CoreServices/Finder.app"
        ]

        var byName: [String: LaunchEntry] = [:]

        for dir in appDirs {
            if dir.hasSuffix(".app") {
                if fm.fileExists(atPath: dir) {
                    let name = URL(fileURLWithPath: dir).deletingPathExtension().lastPathComponent
                    byName[name] = LaunchEntry(
                        name: name,
                        subtitle: "CoreServices",
                        path: dir,
                        kind: .app,
                        priorityRank: rankFor(name)
                    )
                }
                continue
            }
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let full = dir + "/" + item
                let name = String(item.dropLast(4))
                if byName[name] == nil {
                    byName[name] = LaunchEntry(
                        name: name,
                        subtitle: prettyParent(dir),
                        path: full,
                        kind: .app,
                        priorityRank: rankFor(name)
                    )
                }
            }
        }

        let folders: [(String, String)] = [
            ("Documents", NSHomeDirectory() + "/Documents"),
            ("Downloads", NSHomeDirectory() + "/Downloads"),
            ("Desktop", NSHomeDirectory() + "/Desktop"),
            (".config", NSHomeDirectory() + "/.config"),
            ("waybar dotfiles", NSHomeDirectory() + "/Documents/Antigravity/waybar")
        ]
        for (label, path) in folders where fm.fileExists(atPath: path) {
            byName["folder:" + label] = LaunchEntry(
                name: label,
                subtitle: prettyParent(path),
                path: path,
                kind: .folder,
                priorityRank: 0
            )
        }

        return byName.values.sorted {
            if $0.priorityRank != $1.priorityRank { return $0.priorityRank > $1.priorityRank }
            if $0.kind != $1.kind { return $0.kind == .app }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func rankFor(_ name: String) -> Int {
        for (idx, p) in priorityHints.enumerated() {
            if name.localizedCaseInsensitiveContains(p) {
                return (priorityHints.count - idx) * 10
            }
        }
        return 0
    }

    private func prettyParent(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private static func translitRuToEn(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            out.append(ruToEn[ch] ?? ch)
        }
        return out
    }

    private struct SearchMeta {
        let lower: String
        let words: [String]
        let initials: String
    }

    private var metaCache: [String: SearchMeta] = [:]

    private func metaFor(_ entry: LaunchEntry) -> SearchMeta {
        if let m = metaCache[entry.path] { return m }
        let low = entry.name.lowercased()
        let words = low.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let initials = String(words.compactMap(\.first))
        let m = SearchMeta(lower: low, words: words, initials: initials)
        metaCache[entry.path] = m
        return m
    }

    private func matchScore(query q: String, meta: SearchMeta, priorityRank: Int, kind: LaunchItemKind) -> Int {
        if q.isEmpty { return 100 + priorityRank }
        let t = meta.lower
        let kindBonus = (kind == .app ? 30 : 0) + priorityRank

        if t == q { return 1200 + kindBonus }
        if t.hasPrefix(q) { return 900 + kindBonus - t.count }

        for w in meta.words where w.hasPrefix(q) {
            return 760 + kindBonus - t.count
        }

        if meta.words.count >= 2 && q.count <= meta.words.count && meta.initials.hasPrefix(q) {
            return 700 + kindBonus
        }

        if let range = t.range(of: q) {
            let offset = t.distance(from: t.startIndex, to: range.lowerBound)
            return 580 + kindBonus - offset * 4
        }

        var qIdx = q.startIndex
        var consecutive = 0
        var bestConsec = 0
        var prevMatched = false
        for ch in t {
            if qIdx < q.endIndex && ch == q[qIdx] {
                qIdx = q.index(after: qIdx)
                consecutive = prevMatched ? consecutive + 1 : 1
                bestConsec = max(bestConsec, consecutive)
                prevMatched = true
            } else {
                prevMatched = false
            }
        }
        if qIdx == q.endIndex {
            return 220 + bestConsec * 25 + kindBonus - t.count
        }
        return 0
    }
}

// MARK: - Safe Arithmetic Evaluator (Zero ObjC exceptions, depth-bounded)

enum SafeMathParser {
    static func evaluateToString(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else { return nil }
        let hasOperator = trimmed.contains("+") || trimmed.contains("-") || trimmed.contains("*") || trimmed.contains("/")
        guard hasOperator else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789.+-*/() ")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }

        var p = Parser(Array(trimmed))
        guard let val = p.parseExpression(depth: 0), !p.hasMore, val.isFinite else { return nil }
        if val.rounded() == val && abs(val) < 1e15 {
            return String(format: "%.0f", val)
        }
        let formatted = String(format: "%.6f", val)
        return formatted.replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    private struct Parser {
        let chars: [Character]
        var idx = 0
        private let maxDepth = 32

        init(_ chars: [Character]) { self.chars = chars }
        var hasMore: Bool {
            mutating get {
                skipSpaces()
                return idx < chars.count
            }
        }

        mutating func skipSpaces() {
            while idx < chars.count && chars[idx] == " " { idx += 1 }
        }

        mutating func parseExpression(depth: Int) -> Double? {
            guard depth < maxDepth, var left = parseTerm(depth: depth + 1) else { return nil }
            while true {
                skipSpaces()
                guard idx < chars.count else { break }
                let op = chars[idx]
                if op == "+" || op == "-" {
                    idx += 1
                    guard let right = parseTerm(depth: depth + 1) else { return nil }
                    left = (op == "+") ? (left + right) : (left - right)
                } else {
                    break
                }
            }
            return left
        }

        mutating func parseTerm(depth: Int) -> Double? {
            guard depth < maxDepth, var left = parseFactor(depth: depth + 1) else { return nil }
            while true {
                skipSpaces()
                guard idx < chars.count else { break }
                let op = chars[idx]
                if op == "*" || op == "/" {
                    idx += 1
                    guard let right = parseFactor(depth: depth + 1) else { return nil }
                    if op == "/" {
                        if right == 0 { return nil }
                        left /= right
                    } else {
                        left *= right
                    }
                } else {
                    break
                }
            }
            return left
        }

        mutating func parseFactor(depth: Int) -> Double? {
            guard depth < maxDepth else { return nil }
            skipSpaces()
            guard idx < chars.count else { return nil }
            if chars[idx] == "-" {
                idx += 1
                return parseFactor(depth: depth + 1).map { -$0 }
            }
            if chars[idx] == "+" {
                idx += 1
                return parseFactor(depth: depth + 1)
            }
            if chars[idx] == "(" {
                idx += 1
                guard let inner = parseExpression(depth: depth + 1) else { return nil }
                skipSpaces()
                guard idx < chars.count && chars[idx] == ")" else { return nil }
                idx += 1
                return inner
            }
            let start = idx
            var dotSeen = false
            while idx < chars.count {
                let c = chars[idx]
                if c.isNumber {
                    idx += 1
                } else if c == "." && !dotSeen {
                    dotSeen = true
                    idx += 1
                } else {
                    break
                }
            }
            if start == idx { return nil }
            return Double(String(chars[start..<idx]))
        }
    }
}
