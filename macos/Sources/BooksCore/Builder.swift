import Foundation

/// Turns opened and closed elements into the text of a book and lists of what is where in it. One pass, no recursion.
final class Builder {
    /// Where an address leads before all parts are known.
    struct Anchor { var place: Place, end: Int }
    private struct Raw { var a: Int, b: Int, href: String, isNote: Bool }

    private struct Frame {
        var element: Sheet.Element
        var ink: Ink = []
        var align: Block.Align?, first: Double?, left = 0.0, right = 0.0, before: Double?, after: Double?
        var heading: Int?, isPre = false, isRTL: Bool?
        var isBlock = false, isHidden = false, isBare = false
        var counter: Int?, ordered = false, close = ""
        var anchor: String?, link: (part: Int, a: Int, href: String, isNote: Bool)?
        /// Inside a drawing only pictures count. How many there were before it.
        var drawing: Int?
        var isTable = false, isRow = false, isCell = false
    }

    private(set) var parts: [PartData] = []
    /// The file each part came from.
    private(set) var files: [String] = []
    private var links: [[Raw]] = []
    private(set) var anchors: [String: Anchor] = [:]
    /// The headings of the book, for one that has no contents of its own.
    private(set) var headings: [Entry] = []
    private(set) var isVertical = false, isRTL = false
    private(set) var letters = 0, marks = 0
    var sheet = Sheet(), work = 0
    /// Gives a picture its name in the book and its size.
    var picture: (String) -> (name: String, width: Int, height: Int)? = { _ in nil }
    /// The file that is read now; stands before `#id` in the names of anchors.
    private(set) var file = ""
    private(set) var title = ""

    private var u: [UInt16] = [], part = PartData(), raw: [Raw] = []
    private var stack: [Frame] = []
    private var start: Int?, frame = Frame(element: .init(name: "", id: nil, classes: [])), hasGap = false, gapHasLine = false
    private var inkNow: Ink = [], inkFrom = 0
    private var marker: String?, breaks = false, goesOn = false, isInTitle = false
    private var waiting: [String] = [], row = 0, column = 0, rowBlocks = 0, tables = 0, isFlat = false
    /// Elements that are too deep are not on the stack; so many are open.
    private var beyond = 0

    static let blocks: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "dl", "dt", "dd", "blockquote", "pre", "table", "caption", "tr", "td", "th", "section", "article", "aside", "header", "footer", "nav", "main", "figure", "figcaption", "body", "html", "address", "center", "details", "summary", "form", "fieldset", "legend", "thead", "tbody", "tfoot", "hgroup", "menu"]
    private static let empty: Set<String> = ["br", "img", "hr", "wbr", "col", "input", "link", "meta", "area", "base", "source", "track", "embed", "param", "image"]
    private static let hidden: Set<String> = ["script", "style", "head", "template", "iframe", "select", "textarea", "rp", "annotation", "annotation-xml", "metadata", "defs", "button"]

    // MARK: Files

    func begin(_ name: String) { file = name; anchors[name] = Anchor(place: Place(parts.count, u.count), end: u.count); title = "" }
    /// Each file begins a new part.
    func end() throws(Trouble) {
        while !stack.isEmpty { try pop() }
        try endBlock()
        cut()
        beyond = 0; tables = 0; isInTitle = false
    }
    private func cut() {
        guard !u.isEmpty else { return }
        flushInk()
        for k in stack.indices { if let l = stack[k].link { if l.part == parts.count, l.a < u.count { raw.append(Raw(a: l.a, b: u.count, href: l.href, isNote: l.isNote)) }; stack[k].link = (parts.count + 1, 0, l.href, l.isNote) } }
        // The sign between two paragraphs is not needed after the last
        if u.last == 10 { u.removeLast() }
        part.text = String(decoding: u, as: UTF16.self)
        let n = u.count
        part.spans = part.spans.compactMap { let b = min($0.b, n); return $0.a < b ? Span(a: $0.a, b: b, ink: $0.ink) : nil }
        parts.append(part)
        files.append(file)
        links.append(raw.map { Raw(a: $0.a, b: min($0.b, n), href: $0.href, isNote: $0.isNote) }.filter { $0.a < $0.b })
        u.removeAll(keepingCapacity: true); part = PartData(); raw = []; inkFrom = 0; inkNow = []
    }

    // MARK: Text

    private var now: Frame { stack.last ?? Frame(element: .init(name: "", id: nil, classes: [])) }
    private static func isSpace(_ c: UInt16) -> Bool { c == 32 || (9...13).contains(c) }
    /// Signs that are written without spaces between the words.
    static func isWide(_ c: UInt16) -> Bool { (0x2E80...0x9FFF).contains(c) || (0xF900...0xFAFF).contains(c) || (0xFF00...0xFFEF).contains(c) || (0xD840...0xD87F).contains(c) }

    func text(_ s: String) throws(Trouble) {
        if isInTitle { if title.count < 500 { title += s }; return }
        let f = now
        if f.isHidden || f.drawing != nil { return }
        for c in s.utf16 {
            if f.isPre {
                if c == 13 { continue }
                if c == 10 { if start != nil { try put(0x2028, f) }; continue }
                if c == 9 { for _ in 0..<4 { try put(32, f) }; continue }
                try put(c, f)
            } else if Self.isSpace(c) {
                hasGap = true
                if c == 10 || c == 13 { gapHasLine = true }
            } else { try put(c, f) }
        }
    }
    private func put(_ c: UInt16, _ f: Frame) throws(Trouble) {
        // Signs that mean something here, or nothing
        if c < 32 || c == 127 || c == 0xAD || c == 0xFEFF || c == 0xFFFE || c == 0xFFFF || c == 0x2029 || (c == 0xFFFC && !isPicture) { return }
        if start == nil {
            start = u.count
            frame = stack.last { $0.isBlock } ?? f
            hasGap = false
        } else if hasGap {
            hasGap = false
            let last = u.last ?? 0
            // Between two Chinese or Japanese signs a line break is no space
            if last != 0x2028, !(gapHasLine && Self.isWide(last) && Self.isWide(c)) { if try !room(f, atGap: true) { append(32, f) } }
        } else { _ = try room(f) }
        gapHasLine = false
        append(c, f)
    }
    private var isPicture = false
    private func append(_ c: UInt16, _ f: Frame) {
        if f.ink != inkNow { flushInk(); inkNow = f.ink }
        u.append(c)
        letters += 1
    }
    private func flushInk() {
        if !inkNow.isEmpty, inkFrom < u.count { part.spans.append(Span(a: inkFrom, b: u.count, ink: inkNow)); marks += 1 }
        inkFrom = u.count
    }
    /// Cuts a paragraph that is too long, where a word ends if there is one.
    private func room(_ f: Frame, atGap: Bool = false) throws(Trouble) -> Bool {
        guard let s = start, u.count - s >= Limits.paragraph, let l = u.last else { return false }
        let isGood = atGap || Self.isSpace(l) || l == 0x2028 || (Self.isWide(l) && !(0xD800...0xDFFF).contains(l))
        guard isGood || (u.count - s >= Limits.paragraph * 2 && !(0xD800...0xDBFF).contains(l) && !(0x300...0x36F).contains(l)) else { return false }
        let was = frame
        try endBlock()
        start = u.count
        frame = was
        goesOn = true
        return true
    }

    // MARK: Paragraphs

    private func endBlock() throws(Trouble) {
        hasGap = false; gapHasLine = false
        guard let s = start else { return }
        start = nil
        while let l = u.last, u.count > s, l == 32 || l == 0x2028 { u.removeLast() }
        let e = u.count
        for w in waiting { anchors[w]?.end = e }
        waiting = []
        guard e > s else { inkFrom = min(inkFrom, e); return }
        var b = Block(a: s, b: e)
        b.heading = frame.heading
        if frame.align != .natural { b.align = frame.align }
        b.first = frame.first
        if frame.left > 0 { b.left = min(10, frame.left) }
        if frame.right > 0 { b.right = min(10, frame.right) }
        b.before = frame.before; b.after = frame.after
        if frame.isPre { b.isPre = true }
        if frame.isRTL ?? Self.isRTL(u[s..<e]) { b.isRTL = true }
        if goesOn { b.goesOn = true; goesOn = false } else { b.marker = marker; if breaks { b.breaks = true } }
        marker = nil; breaks = false
        if tables == 1, !isFlat, stack.contains(where: \.isCell), stack.contains(where: \.isRow), column >= 0 { b.cell = .init(row: row, column: column, columns: 1, wide: 1); rowBlocks += 1; if rowBlocks > 60 || e - rowStart > Limits.paragraph { flatten() } }
        if isFlat { b.cell = nil }
        part.blocks.append(b)
        if let h = b.heading, h <= 3, b.goesOn == nil, headings.count < 5_000 { headings.append(Entry(title: String(decoding: u[s..<e], as: UTF16.self).tidy(120), depth: h - 1, place: Place(parts.count, s))) }
        if part.title == nil, b.heading != nil { part.title = String(decoding: u[s..<e], as: UTF16.self).tidy(120) }
        u.append(10)
        letters += 1; marks += 1
        guard letters <= Limits.letters, marks <= Limits.marks else { throw Trouble("The book has more text than Novrin Books opens (30 million letters).") }
        if u.count >= Limits.part, tables == 0 || isFlat { cut() }
    }
    private static func isRTL(_ s: ArraySlice<UInt16>) -> Bool {
        for c in s.prefix(400) {
            if (0x590...0x8FF).contains(c) || (0xFB1D...0xFDFF).contains(c) || (0xFE70...0xFEFE).contains(c) { return true }
            if (65...90).contains(c) || (97...122).contains(c) || (0xC0...0x58F).contains(c) || (0x900...0x1FFF).contains(c) || Self.isWide(c) { return false }
        }
        return false
    }
    private var rowStart = 0, rowFirst = 0
    /// A table that is too much for columns is read field after field.
    private func flatten() { isFlat = true; for k in part.blocks.indices.reversed() { if part.blocks[k].cell == nil { break }; part.blocks[k].cell = nil } }

    // MARK: Elements

    func open(_ name: String, _ a: [String: String], isEmpty: Bool) throws(Trouble) {
        if name == "title", now.drawing == nil, stack.count < 4 || stack.contains(where: { $0.element.name == "head" }) { isInTitle = !isEmpty; return }
        // `<p>` ends a paragraph, `<li>` an item, and so on
        switch name {
        case "li": try closeUntil("li", stops: ["ul", "ol", "menu"])
        case "td", "th":
            try closeUntil("td", stops: ["tr", "table"]); try closeUntil("th", stops: ["tr", "table"])
            // A field without a row gets one, as in every browser
            if tables == 1, let t = stack.lastIndex(where: \.isTable), !stack[t...].contains(where: \.isRow), stack.count < Limits.depth - 2 { try open("tr", [:], isEmpty: false) }
        case "tr": try closeUntil("tr", stops: ["table"])
        case "dt", "dd": try closeUntil("dt", stops: ["dl"]); try closeUntil("dd", stops: ["dl"])
        default: break
        }
        if Self.blocks.contains(name), stack.contains(where: { $0.element.name == "p" }) { try closeUntil("p", stops: ["td", "th", "li", "div", "blockquote", "table"]) }
        guard stack.count < Limits.depth else { if !isEmpty, !Self.empty.contains(name) { beyond += 1 }; if Self.blocks.contains(name) { try endBlock() }; return }

        let up = now
        var f = Frame(element: .init(name: name, id: a["id"] ?? a["xml:id"], classes: (a["class"] ?? "").split(whereSeparator: \.isWhitespace).prefix(20).map(String.init)))
        f.ink = up.ink; f.align = up.align; f.first = up.first; f.left = up.left; f.right = up.right; f.heading = up.heading; f.isPre = up.isPre; f.isRTL = up.isRTL; f.drawing = up.drawing
        f.isHidden = up.isHidden || Self.hidden.contains(name) || a["hidden"] != nil
        f.isBlock = Self.blocks.contains(name)
        var first: Double?, left = 0.0, right = 0.0
        switch name {
        case "b", "strong": f.ink.insert(.bold)
        case "i", "em", "cite", "var", "dfn": f.ink.insert(.italic)
        case "code", "tt", "kbd", "samp": f.ink.insert(.mono)
        case "pre": f.ink.insert(.mono); f.isPre = true
        case "sup": f.ink.insert(.raised)
        case "sub": f.ink.insert(.lowered)
        case "small", "rt": f.ink.insert(.small)
        case "u", "ins": f.ink.insert(.under)
        case "s", "del", "strike": f.ink.insert(.strike)
        case "h1", "h2", "h3", "h4", "h5", "h6": f.heading = Int(name.dropFirst()); first = 0
        case "blockquote": left = 2; right = 2
        case "aside": left = 1.5
        case "dd": left = 2
        case "dt", "th": f.ink.insert(.bold)
        case "center": f.align = .center
        case "figcaption", "caption": f.ink.insert(.small); f.align = .center; first = 0
        case "ul", "ol", "menu": left = 1.7; first = 0; f.ordered = name == "ol"; f.counter = f.ordered ? min(1_000_000, max(-1_000_000, Int(a["start"] ?? "") ?? 1)) : 0
        case "table": first = 0
        default: break
        }
        if let d = a["dir"]?.lowercased() { f.isRTL = d == "rtl" ? true : d == "ltr" ? false : nil }
        var d = sheet.count > 0 ? sheet.look(stack.map(\.element) + [f.element], &work) : Declared()
        if let s = a["style"] { d.add(Declared(s)) }
        func set(_ i: Ink, _ on: Bool?) { if let on { if on { f.ink.insert(i) } else { f.ink.remove(i) } } }
        set(.bold, f.heading == nil ? d.bold : nil); set(.italic, d.italic); set(.mono, d.mono); set(.small, d.small); set(.caps, d.caps)
        if d.under == true { f.ink.insert(.under) }
        if d.strike == true { f.ink.insert(.strike) }
        if let r = d.raise, name != "sup", name != "sub" { set(.raised, r > 0); set(.lowered, r < 0) }
        if d.isHidden == true { f.isHidden = true }
        if let r = d.isRTL { f.isRTL = r }
        if let p = d.isPre { f.isPre = p }
        if d.isBlock == true { f.isBlock = true }
        if f.isBlock, name != "html", name != "body" {
            if let x = d.align ?? ["center": .center, "right": .right, "left": .left][a["align"]?.lowercased() ?? ""] { f.align = x }
            f.first = d.first ?? first ?? f.first
            f.left += d.left ?? left; f.right += d.right ?? right
            f.before = d.before; f.after = d.after
            f.isBare = d.isBare ?? false
            if d.breaks == true { breaks = true }
        }
        if name == "html" || name == "body" || parts.isEmpty && u.isEmpty { if d.isVertical == true { isVertical = true }; if f.isRTL == true, name == "html" || name == "body" { isRTL = true } }

        if f.isBlock { try endBlock() }
        if let i = f.element.id ?? (name == "a" ? a["name"] : nil), !f.isHidden, anchors.count < Limits.marks {
            let key = file + "#" + i
            if anchors[key] == nil { anchors[key] = Anchor(place: Place(parts.count, u.count + (hasGap && start != nil ? 1 : 0)), end: u.count); f.anchor = key }
        }
        if f.isHidden { if !isEmpty, !Self.empty.contains(name) { stack.append(f) }; return }

        switch name {
        case "br": hasGap = false; if start != nil { try put(0x2028, f) }; return
        case "wbr": return
        case "hr": try endBlock(); f.align = .center; f.isBlock = true; f.first = 0; stack.append(f); try text("∗ ∗ ∗"); try pop(); return
        case "img", "image": try image(a, f); return
        case "li":
            if let k = stack.lastIndex(where: { $0.counter != nil }) {
                if let v = Int(a["value"] ?? ""), (-999_999...999_999).contains(v) { stack[k].counter = v }
                if !f.isBare, !stack[k].isBare { marker = stack[k].ordered ? "\(stack[k].counter ?? 1)." : "•" }
                stack[k].counter = (stack[k].counter ?? 0) &+ 1
            }
        case "table": tables += 1; f.isTable = true; if tables == 1 { isFlat = false } else { flatten() }
        case "tr": if tables == 1 { f.isRow = true; row += 1; column = -1; rowBlocks = 0; rowStart = u.count; rowFirst = part.blocks.count }
        case "td", "th": if tables == 1 { f.isCell = true; column += 1 }
        case "math": if let t = a["alttext"], !t.isEmpty { try text(" " + t + " "); f.isHidden = true }
        case "svg": f.drawing = part.pictures.count
        case "q": f.close = "”"; stack.append(f); try text("“"); return
        case "rt": f.close = ")"; stack.append(f); try text("("); return
        case "a":
            if let h = a["href"] ?? a["xlink:href"], !h.isEmpty, h.utf8.count < 4_000 {
                let type = (a["epub:type"] ?? "") + " " + (a["role"] ?? "")
                f.link = (parts.count, start == nil ? u.count : u.count + (hasGap ? 1 : 0), h, type.contains("noteref") || up.ink.contains(.raised))
            }
        default: break
        }
        if isEmpty || Self.empty.contains(name) { stack.append(f); try pop() } else { stack.append(f) }
    }
    private func image(_ a: [String: String], _ f: Frame) throws(Trouble) {
        let alt = (a["alt"] ?? "").tidy(300), s = a["src"] ?? a["xlink:href"] ?? a["href"] ?? ""
        if let p = picture(s) {
            isPicture = true
            defer { isPicture = false }
            try put(0xFFFC, f)
            part.pictures.append(Picture(at: u.count - 1, name: p.name, width: p.width, height: p.height, alt: alt))
            marks += 1
        } else { try text(alt.isEmpty ? " [Picture] " : " [Picture: \(alt)] ") }
    }
    func close(_ name: String) throws(Trouble) {
        if name == "title", isInTitle { isInTitle = false; return }
        if Self.empty.contains(name) { return }
        if beyond > 0 { beyond -= 1; if Self.blocks.contains(name) { try endBlock() }; return }
        guard let k = stack.lastIndex(where: { $0.element.name == name }) else { return }
        // An end that does not fit may close small things, but not a whole page
        if !Self.blocks.contains(name), stack[(k + 1)...].contains(where: \.isBlock) { return }
        while stack.count > k { try pop() }
    }
    private func closeUntil(_ name: String, stops: Set<String>) throws(Trouble) {
        var k = stack.count - 1
        while k >= 0 { if stack[k].element.name == name { while stack.count > k { try pop() }; return }; if stops.contains(stack[k].element.name) { return }; k -= 1 }
    }
    private func pop() throws(Trouble) {
        guard let f = stack.last else { return }
        if !f.close.isEmpty, !f.isHidden { hasGap = false; try text(f.close) }
        if f.element.name == "svg", !f.isHidden, f.drawing == part.pictures.count, stack.dropLast().last?.drawing == nil { stack[stack.count - 1].drawing = nil; try text(" [Drawing] ") }
        if let l = f.link, l.part == parts.count, u.count > l.a { raw.append(Raw(a: l.a, b: u.count, href: l.href, isNote: l.isNote)); marks += 1 }
        // The paragraph is ended while its element still counts
        if f.isBlock { try endBlock() }
        if let n = f.anchor { if f.isBlock { if let p = anchors[n]?.place { anchors[n]?.end = p.part == parts.count ? u.count : parts[p.part].text.utf16.count } } else if start != nil { waiting.append(n) } else if let p = anchors[n]?.place, p.part == parts.count { anchors[n]?.end = u.count; } }
        if f.isRow {
            let n = column + 1
            if !isFlat, (2...8).contains(n) { for k in rowFirst..<part.blocks.count where part.blocks[k].cell != nil { part.blocks[k].cell?.columns = n } } else if rowFirst <= part.blocks.count { for k in rowFirst..<part.blocks.count { part.blocks[k].cell = nil } }
        }
        stack.removeLast()
        // A long table is cut between two rows
        if f.isRow, tables == 1, u.count >= Limits.part { cut() }
        if f.isTable { tables = max(0, tables - 1); if tables == 0, u.count >= Limits.part { cut() } }
    }

    // MARK: The end

    /// Reads a whole file.
    func read(_ text: String, isXML: Bool) throws(Trouble) {
        var m = Markup(text, isXML: isXML)
        while let t = m.next() {
            switch t {
            case .open(let n, let a, let e): try open(n, a, isEmpty: e)
            case .close(let n): try close(n)
            case .text(let s): try self.text(s)
            }
        }
    }
    /// A place that is really there: an anchor behind the last word of a part stands at its end.
    func real(_ p: Place) -> Place {
        guard !parts.isEmpty else { return Place(0, 0) }
        guard p.part < parts.count else { return Place(parts.count - 1, max(0, lengths[parts.count - 1])) }
        return Place(p.part, min(p.at, lengths[p.part]))
    }
    private lazy var lengths = parts.map { $0.text.utf16.count }

    /// Solves the links. `target` gives the name of an anchor, or nil for one that leads out of the book.
    func finish(_ target: (_ file: Int, _ href: String) -> String?) {
        if parts.isEmpty { parts = [PartData()]; links = [[]]; files = [file] }
        for n in parts.indices {
            var out: [Link] = []
            let units = links[n].isEmpty ? [] : Array(parts[n].text.utf16)
            for r in links[n].sorted(by: { ($0.a, $0.b) < ($1.a, $1.b) }) where r.a >= (out.last?.b ?? 0) {
                var l = Link(a: r.a, b: r.b)
                let low = r.href.trimmingCharacters(in: .whitespacesAndNewlines)
                if let s = Self.web(low) { l.web = s } else if let k = target(n, low), let x = anchors[k] {
                    let p = real(x.place)
                    l.to = p
                    if k.contains("#") {
                        let e = min(x.end, lengths[p.part])
                        // The sign of a note is short: a number or a star
                        let sign = String(decoding: units[safe: r.a..<min(r.b, r.a + 12)], as: UTF16.self).trimmingCharacters(in: CharacterSet(charactersIn: "[]() \u{A0}"))
                        if e > p.at, r.isNote || (sign.count <= 3 && !sign.isEmpty && sign.allSatisfy { $0.isNumber || "*†‡§".contains($0) }) { l.isNote = true; l.end = min(e, p.at + 4_000) }
                    }
                } else { continue }
                out.append(l)
            }
            parts[n].links = out
        }
    }
    /// Only these leave the book, and only after a question.
    static func web(_ s: String) -> String? {
        guard s.utf8.count < 2_000, let c = URLComponents(string: s), let k = c.scheme?.lowercased() else { return nil }
        if k == "http" || k == "https" { return c.host?.isEmpty == false && c.user == nil && c.password == nil ? s : nil }
        return k == "mailto" ? s : nil
    }
}
extension Array {
    subscript(safe r: Range<Int>) -> ArraySlice<Element> { self[Swift.min(Swift.max(0, r.lowerBound), count)..<Swift.min(Swift.max(0, r.upperBound), count)] }
}
