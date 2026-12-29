import Foundation

/// The little of a style sheet that is used. Everything else is passed over.
struct Declared {
    var bold: Bool?, italic: Bool?, mono: Bool?, small: Bool?, raise: Int?, under: Bool?, strike: Bool?, caps: Bool?
    var align: Block.Align?, first: Double?, left: Double?, right: Double?, before: Double?, after: Double?
    var isHidden: Bool?, isPre: Bool?, breaks: Bool?, isRTL: Bool?, isVertical: Bool?, isBare: Bool?
    var isBlock: Bool?

    mutating func add(_ o: Declared) {
        func put<T>(_ a: inout T?, _ b: T?) { if let b { a = b } }
        put(&bold, o.bold); put(&italic, o.italic); put(&mono, o.mono); put(&small, o.small); put(&raise, o.raise); put(&under, o.under); put(&strike, o.strike); put(&caps, o.caps)
        put(&align, o.align); put(&first, o.first); put(&left, o.left); put(&right, o.right); put(&before, o.before); put(&after, o.after)
        put(&isHidden, o.isHidden); put(&isPre, o.isPre); put(&breaks, o.breaks); put(&isRTL, o.isRTL); put(&isVertical, o.isVertical); put(&isBare, o.isBare); put(&isBlock, o.isBlock)
    }

    /// `font-weight: bold; margin: 0 1em`
    init() {}
    init(_ css: some StringProtocol) {
        for d in css.split(separator: ";").prefix(200) {
            guard let c = d.firstIndex(of: ":") else { continue }
            let name = d[..<c].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = d[d.index(after: c)...].prefix(200).replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch name {
            case "font-weight": bold = ["bold", "bolder", "600", "700", "800", "900"].contains(value)
            case "font-style": italic = value.hasPrefix("italic") || value.hasPrefix("oblique")
            case "font-family": if value.contains("monospace") || value.contains("courier") { mono = true }
            case "font-variant", "font-variant-caps": caps = value.contains("small-caps")
            case "font-size": if let e = Self.length(value, of: 1) { small = e < 0.92 } else if value == "smaller" || value.hasSuffix("small") { small = true }
            case "vertical-align": raise = value == "super" ? 1 : value == "sub" ? -1 : 0
            case "text-decoration", "text-decoration-line": under = value.contains("underline"); strike = value.contains("line-through")
            case "text-align": align = ["center": .center, "right": .right, "end": .right, "left": .left][value] ?? .natural
            case "text-indent": first = Self.length(value, of: 25).map { min(6, max(-6, $0)) }
            case "margin-left", "padding-left", "margin-inline-start": left = Self.length(value, of: 25)
            case "margin-right", "padding-right", "margin-inline-end": right = Self.length(value, of: 25)
            case "margin-top": before = Self.length(value, of: 25)
            case "margin-bottom": after = Self.length(value, of: 25)
            case "margin":
                let v = value.split(separator: " ").map { Self.length($0, of: 25) ?? 0 }
                if let t = v.first { before = t; right = v.count > 1 ? v[1] : t; after = v.count > 2 ? v[2] : t; left = v.count > 3 ? v[3] : right }
            case "display": isHidden = value == "none"; if value == "block" { isBlock = true } else if value == "inline" { isBlock = false }
            case "visibility": if value == "hidden" { isHidden = true }
            case "white-space": isPre = value.hasPrefix("pre")
            case "page-break-before", "break-before": breaks = ["always", "page", "left", "right"].contains(value)
            case "direction": isRTL = value == "rtl"
            case "writing-mode", "-epub-writing-mode", "-webkit-writing-mode": isVertical = value.hasPrefix("vertical") || value == "tb-rl"
            case "list-style", "list-style-type": isBare = value.contains("none")
            default: break
            }
        }
        for k in [\Declared.left, \.right, \.before, \.after] { if let x = self[keyPath: k] { self[keyPath: k] = min(8, max(0, x)) } }
    }
    /// In sizes of the letter. `whole` is what 100 % are.
    static func length(_ s: some StringProtocol, of whole: Double) -> Double? {
        if s == "0" { return 0 }
        for (unit, k) in [("rem", 1.0), ("em", 1), ("ex", 0.5), ("ch", 0.5), ("px", 1 / 16.0), ("pt", 1 / 12.0), ("%", whole / 100), ("cm", 2.36), ("mm", 0.236), ("in", 6)] where s.hasSuffix(unit) {
            return Double(s.dropLast(unit.count).trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 * k : nil }
        }
        return nil
    }
}

/// The style sheets of a book.
struct Sheet {
    /// `p.note#x`
    struct Simple {
        var tag: String?, id: String?, classes: [String] = []
        func fits(_ e: Element) -> Bool { (tag == nil || tag == e.name) && (id == nil || id == e.id) && classes.allSatisfy(e.classes.contains) }
    }
    struct Element { let name: String, id: String?, classes: [String] }
    private struct Rule { let chain: [(Simple, isChild: Bool)]; let weight: Int; let declared: Declared }
    private var rules: [Rule] = [], byTag: [String: [Int]] = [:], byClass: [String: [Int]] = [:], byID: [String: [Int]] = [:], all: [Int] = []
    var count: Int { rules.count }

    mutating func add(_ css: String) {
        let b = Array(css.utf8)
        var k = 0
        func text(_ r: Range<Int>) -> String { String(decoding: b[r], as: UTF8.self) }
        /// Comments may stand anywhere.
        func clean(_ s: String) -> String {
            guard s.contains("/*") else { return s }
            var out = "", rest = s[...]
            while let r = rest.range(of: "/*") { out += rest[..<r.lowerBound]; guard let e = rest.range(of: "*/", range: r.upperBound..<rest.endIndex) else { return out }; rest = rest[e.upperBound...] }
            return out + rest
        }
        while k < b.count, rules.count < Limits.rules {
            // Up to { or ; or a needless }
            let start = k
            while k < b.count, b[k] != 123, b[k] != 59, b[k] != 125 {
                if b[k] == 47, k + 1 < b.count, b[k + 1] == 42 { k += 2; while k + 1 < b.count, !(b[k] == 42 && b[k + 1] == 47) { k += 1 }; k += 1 }
                k += 1
            }
            guard k < b.count else { return }
            let head = clean(text(min(start, k)..<k)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard b[k] == 123 else { k += 1; continue }
            k += 1
            if head.hasPrefix("@") {
                let h = head.lowercased()
                // The rules inside count as any others
                if h.hasPrefix("@media"), h.contains("all") || h.contains("screen"), !h.contains("not") { continue }
                var depth = 1
                while k < b.count, depth > 0 { if b[k] == 123 { depth += 1 } else if b[k] == 125 { depth -= 1 }; k += 1 }
                continue
            }
            let body = k
            while k < b.count, b[k] != 125 { k += 1 }
            let d = Declared(clean(text(body..<k)))
            k += 1
            for s in head.split(separator: ",").prefix(100) where rules.count < Limits.rules { add(s, d) }
        }
    }
    private mutating func add(_ selector: Substring, _ d: Declared) {
        var chain: [(Simple, isChild: Bool)] = [], isChild = false, weight = 0
        for w in selector.replacingOccurrences(of: ">", with: " > ").split(whereSeparator: \.isWhitespace) {
            if w == ">" { isChild = true; continue }
            // What is not understood must not fit by accident
            guard !w.contains(where: { "+~:[]*\\()".contains($0) }) || w == "*", chain.count < 8 else { return }
            var s = Simple(), at = w.startIndex
            if w != "*" {
                while at < w.endIndex {
                    let kind = w[at], from = kind == "." || kind == "#" ? w.index(after: at) : at
                    let to = w[from...].firstIndex { $0 == "." || $0 == "#" } ?? w.endIndex
                    guard to > from else { return }
                    let n = String(w[from..<to])
                    if kind == "." { s.classes.append(n); weight += 1_000 } else if kind == "#" { s.id = n; weight += 1_000_000 } else { s.tag = Markup.plain(n); weight += 1 }
                    at = to
                }
            }
            chain.append((s, isChild))
            isChild = false
        }
        guard let last = chain.last?.0 else { return }
        let n = rules.count
        rules.append(Rule(chain: chain, weight: weight, declared: d))
        if let i = last.id { byID[i, default: []].append(n) } else if let c = last.classes.first { byClass[c, default: []].append(n) } else if let t = last.tag { byTag[t, default: []].append(n) } else { all.append(n) }
    }

    /// What the sheets say about the last of the open elements. `work` counts comparisons.
    func look(_ open: [Element], _ work: inout Int) -> Declared {
        var out = Declared()
        guard let e = open.last, work < Limits.compares else { return out }
        var hits: [Int] = []
        func test(_ list: [Int]?) {
            for n in list ?? [] {
                guard work < Limits.compares else { return }
                if fits(rules[n].chain, open, &work) { hits.append(n) }
            }
        }
        test(all); test(byTag[e.name]); for c in Set(e.classes) { test(byClass[c]) }; if let i = e.id { test(byID[i]) }
        for n in hits.sorted(by: { (rules[$0].weight, $0) < (rules[$1].weight, $1) }) { out.add(rules[n].declared) }
        return out
    }
    /// From the right to the left, always taking the nearest fitting one: with `>` in the middle this can miss a rule, but never takes more than one pass.
    private func fits(_ chain: [(Simple, isChild: Bool)], _ open: [Element], _ work: inout Int) -> Bool {
        var e = open.count - 1, c = chain.count - 1
        work += 1
        guard chain[c].0.fits(open[e]) else { return false }
        while c > 0 {
            let isChild = chain[c].isChild
            c -= 1; e -= 1
            if isChild { work += 1; guard e >= 0, chain[c].0.fits(open[e]) else { return false } } else {
                while e >= 0 { work += 1; if chain[c].0.fits(open[e]) { break }; e -= 1 }
                guard e >= 0 else { return false }
            }
        }
        return true
    }
}
