import AppKit
import CoreText

/// A part of a book set in lines and pages. Its own directions are "along" the line and "down" from line to line; for vertical text the window turns it.
public final class Flow: @unchecked Sendable {
    public struct Line {
        public let a: Int, b: Int
        /// Where it stands: from the left, from the top of the whole part, its height, and its letters' line from its top.
        public let x: Double, top: Double, height: Double, base: Double, width: Double
        let line: CTLine
        let marker: (line: CTLine, x: Double)?
        /// Pieces that run in different directions need more care.
        let isMixed: Bool
        /// The stretch it may fill, for finding what was hit in a table.
        let from: Double, room: Double
    }
    public struct Page: Hashable, Sendable { public let lines: Range<Int>, top: Double, height: Double }
    public struct Spot { public let picture: Picture, frame: CGRect }

    public let part: Part, width: Double, isVertical: Bool
    public let lines: [Line], pages: [Page], height: Double, spots: [Spot]
    public let unit: Double

    public static func font(_ l: Look, _ ink: Ink = [], _ scale: Double = 1) -> CTFont {
        let size = l.size * scale * (ink.contains(.small) ? 0.85 : 1) * (ink.contains(.raised) || ink.contains(.lowered) ? 0.7 : 1)
        func system(_ d: NSFontDescriptor.SystemDesign) -> NSFont { let f = NSFont.systemFont(ofSize: size); return f.fontDescriptor.withDesign(d).flatMap { NSFont(descriptor: $0, size: size) } ?? f }
        func named(_ n: String) -> NSFont { NSFont(name: n, size: size) ?? system(.serif) }
        var f: NSFont = switch l.face {
        case .serif: system(.serif)
        case .charter: named("Charter-Roman")
        case .georgia: named("Georgia")
        case .palatino: named("Palatino-Roman")
        case .sans: system(.default)
        case .avenir: named("AvenirNext-Regular")
        case .rounded: system(.rounded)
        case .mono: system(.monospaced)
        }
        if ink.contains(.mono) { f = system(.monospaced) }
        var t: NSFontDescriptor.SymbolicTraits = []
        if ink.contains(.bold) { t.insert(.bold) }
        if ink.contains(.italic) { t.insert(.italic) }
        if !t.isEmpty, let g = NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(t), size: size) { f = g }
        if ink.contains(.caps) { f = NSFont(descriptor: f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kLowerCaseType, .selectorIdentifier: kLowerCaseSmallCapsSelector]]]), size: size) ?? f }
        return f as CTFont
    }

    /// One step that must not be cut by the end of a page.
    private struct Step { var lines: Range<Int>, top: Double, bottom: Double, holds: Bool, breaks: Bool }
    static let field = NSAttributedString.Key("novrin.link"), lineUnder = NSAttributedString.Key("novrin.under"), lineThrough = NSAttributedString.Key("novrin.strike")

    /// `height` is that of a page; nil for one long page.
    public init(_ part: Part, look: Look, width: Double, height: Double?, isVertical: Bool = false) {
        let width = max(60, width), page = height.map { max(80, $0) }, l = look.sound, em = l.size
        (self.part, self.width, self.isVertical, unit) = (part, width, isVertical, em)
        let d = part.data
        var fonts: [Int: CTFont] = [:]
        func font(_ i: Ink, _ scale: Double) -> CTFont { let k = i.rawValue << 8 | Int(scale * 100); if let f = fonts[k] { return f }; let f = Self.font(l, i, scale); fonts[k] = f; return f }
        func scale(_ b: Block) -> Double { b.heading.map { [1.7, 1.4, 1.2, 1.08, 1, 1][$0 - 1] } ?? 1 }

        var lines: [Line] = [], steps: [Step] = [], y = 0.0, spots: [Spot] = []
        var nextSpan = 0, nextLink = 0, nextPicture = 0

        /// The paragraph with its fonts. Colours come only when it is drawn.
        func dressed(_ b: Block, _ room: Double) -> NSMutableAttributedString {
            let s = scale(b), base: Ink = b.heading != nil ? .bold : []
            let t = NSMutableAttributedString(string: part.text.substring(with: NSRange(location: b.a, length: b.b - b.a)))
            let whole = NSRange(location: 0, length: t.length)
            var way = b.isRTL == true ? CTWritingDirection.rightToLeft : .leftToRight
            let style = withUnsafeMutablePointer(to: &way) { p in var k = CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size, value: p); return CTParagraphStyleCreate(&k, 1) }
            var a: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font(base, s), .init(kCTForegroundColorFromContextAttributeName as String): true, .init(kCTParagraphStyleAttributeName as String): style]
            if isVertical { a[.init(kCTVerticalFormsAttributeName as String)] = true }
            t.setAttributes(a, range: whole)
            while nextSpan < d.spans.count, d.spans[nextSpan].b <= b.a { nextSpan += 1 }
            var k = nextSpan
            while k < d.spans.count, d.spans[k].a < b.b {
                let x = max(d.spans[k].a, b.a), z = min(d.spans[k].b, b.b), i = d.spans[k].ink
                if z > x {
                    let r = NSRange(location: x - b.a, length: z - x)
                    t.addAttribute(.init(kCTFontAttributeName as String), value: font(i.union(base).subtracting([.under, .strike]), s), range: r)
                    if i.contains(.raised) { t.addAttribute(.init(kCTBaselineOffsetAttributeName as String), value: em * s * 0.36, range: r) }
                    if i.contains(.lowered) { t.addAttribute(.init(kCTBaselineOffsetAttributeName as String), value: -em * s * 0.14, range: r) }
                    if i.contains(.under) { t.addAttribute(Self.lineUnder, value: true, range: r) }
                    if i.contains(.strike) { t.addAttribute(Self.lineThrough, value: true, range: r) }
                }
                k += 1
            }
            while nextLink < d.links.count, d.links[nextLink].b <= b.a { nextLink += 1 }
            k = nextLink
            while k < d.links.count, d.links[k].a < b.b { let x = max(d.links[k].a, b.a), z = min(d.links[k].b, b.b); if z > x { t.addAttribute(Self.field, value: k, range: NSRange(location: x - b.a, length: z - x)) }; k += 1 }
            while nextPicture < d.pictures.count, d.pictures[nextPicture].at < b.a { nextPicture += 1 }
            k = nextPicture
            while k < d.pictures.count, d.pictures[k].at < b.b {
                let p = d.pictures[k]
                var w = Double(p.width), h = Double(p.height)
                // It stands upright while the lines are turned
                if isVertical { swap(&w, &h) }
                // Small signs grow with the letters
                if h <= 40, b.b - b.a > 1 { w *= em / 16; h *= em / 16 }
                let most = (page ?? 1_200) * 0.94, m = min(1, room / w, most / h)
                w = max(2, w * m); h = max(2, h * m)
                t.addAttribute(.init(kCTRunDelegateAttributeName as String), value: Self.delegate(w, h), range: NSRange(location: p.at - b.a, length: 1))
                k += 1
            }
            return t
        }
        /// Sets a paragraph into a stretch and gives back its lines' number and where it ends.
        func set(_ b: Block, from: Double, room full: Double, top: Double, isCell: Bool) -> Double {
            let s = scale(b), left = min((b.left ?? 0) * em, full * 0.4), right = min((b.right ?? 0) * em, full * 0.3)
            let x0 = from + (b.isRTL == true ? right : left), room = max(30, full - left - right)
            let t = dressed(b, room), setter = CTTypesetterCreateWithAttributedString(t)
            let space = em * s * (b.heading != nil ? min(l.spacing, 1.3) : b.isPre == true ? min(l.spacing, 1.35) : l.spacing)
            let first = b.goesOn == true || b.align == .center ? 0 : min(room * 0.4, max(-left, (b.first ?? 0) * em))
            var at = 0, y = top, isFirst = true
            while at < t.length {
                let inset = isFirst ? first : 0, w = max(20, room - inset)
                let n = min(t.length - at, max(1, CTTypesetterSuggestLineBreak(setter, at, w)))
                var line = CTTypesetterCreateLine(setter, CFRange(location: at, length: n))
                var up: CGFloat = 0, down: CGFloat = 0, lead: CGFloat = 0
                var wide = CTLineGetTypographicBounds(line, &up, &down, &lead)
                let tail = CTLineGetTrailingWhitespaceWidth(line), isRTL = b.isRTL == true
                let isLast = at + n >= t.length || part.text.character(at: b.a + at + n - 1) == 0x2028
                if l.justifies, !isLast, b.align == nil, b.heading == nil, b.isPre != true, wide - tail > w * 0.7, let j = CTLineCreateJustifiedLine(line, 1, w) { line = j; wide = CTLineGetTypographicBounds(line, &up, &down, &lead) }
                let seen = wide - CTLineGetTrailingWhitespaceWidth(line)
                let align = b.align ?? .natural, toRight = align == .right || (isRTL && align != .left && align != .center)
                var x = x0 + (isRTL ? 0 : inset)
                if align == .center { x += (w - seen) / 2 } else if toRight { x += w - seen }
                // The space at the end of such a line stands on its left
                if isRTL { x -= wide - seen }
                let high = max(space, (up + down) * 1.04)
                var marker: (CTLine, Double)?
                if isFirst, let m = b.marker {
                    let q = CTLineCreateWithAttributedString(NSAttributedString(string: m, attributes: [.init(kCTFontAttributeName as String): font([], 1), .init(kCTForegroundColorFromContextAttributeName as String): true])), z = CTLineGetTypographicBounds(q, nil, nil, nil)
                    marker = (q, isRTL ? x0 + room + 0.5 * em : x0 - z - 0.5 * em)
                }
                let runs = CTLineGetGlyphRuns(line) as! [CTRun]
                let mixed = isRTL || runs.contains { CTRunGetStatus($0).contains(.rightToLeft) }
                lines.append(Line(a: b.a + at, b: b.a + at + n, x: x, top: y, height: high, base: (high - up - down) / 2 + up, width: wide, line: line, marker: marker, isMixed: mixed, from: isCell ? from : 0, room: isCell ? full : width))
                y += high
                at += n
                isFirst = false
            }
            return y
        }
        func gap(_ b: Block) -> (Double, Double) {
            if let h = b.heading { return ((b.before ?? (h < 3 ? 1.6 : 1.2)) * em, (b.after ?? 0.7) * em) }
            let usual = b.marker != nil ? 0.25 : 0.7
            return ((b.before ?? usual) * em, (b.after ?? usual) * em)
        }

        var k = 0, after = 0.0
        while k < d.blocks.count {
            let b = d.blocks[k]
            if let c = b.cell {
                // All fields of the row stand beside each other
                var e = k
                while e < d.blocks.count, d.blocks[e].cell?.row == c.row { e += 1 }
                let column = (width - Double(c.columns - 1) * em) / Double(c.columns), top = y + max(after, em * 0.3)
                let was = (nextSpan, nextLink, nextPicture), firstLine = lines.count
                var bottom = top
                if column > em * 3 {
                    var ends: [Int: Double] = [:]
                    for n in k..<e {
                        let q = d.blocks[n].cell!, from = Double(b.isRTL == true ? c.columns - q.column - q.wide : q.column) * (column + em)
                        ends[q.column] = set(d.blocks[n], from: from, room: column * Double(q.wide) + em * Double(q.wide - 1), top: ends[q.column].map { $0 + em * 0.3 } ?? top, isCell: true)
                    }
                    bottom = ends.values.max() ?? top
                }
                if column <= em * 3 || bottom - top > (page ?? .infinity) {
                    // Too narrow or too high: one after the other
                    lines.removeSubrange(firstLine...)
                    (nextSpan, nextLink, nextPicture) = was
                    y = top
                    for n in k..<e { let f = lines.count; y = set(d.blocks[n], from: 0, room: width, top: y, isCell: false); for q in f..<lines.count { steps.append(Step(lines: q..<q + 1, top: lines[q].top, bottom: lines[q].top + lines[q].height, holds: false, breaks: false)) } }
                } else {
                    y = bottom
                    steps.append(Step(lines: firstLine..<lines.count, top: top, bottom: bottom, holds: false, breaks: false))
                }
                after = em * 0.3
                k = e
                continue
            }
            let g = gap(b), f = lines.count
            if b.goesOn != true, f > 0 { y += max(after, g.0) }
            y = set(b, from: 0, room: width, top: y, isCell: false)
            let count = lines.count - f
            for q in f..<lines.count {
                // A heading stays with what follows; one line of a long paragraph does not stay alone
                steps.append(Step(lines: q..<q + 1, top: lines[q].top, bottom: lines[q].top + lines[q].height, holds: b.heading != nil || (count > 2 && (q == f || q == lines.count - 2)), breaks: q == f && b.breaks == true && f > 0))
            }
            after = g.1
            k += 1
        }

        var pages: [Page] = []
        if let page {
            var from = 0
            while from < steps.count {
                let top = steps[from].top
                var to = from + 1
                while to < steps.count, steps[to].bottom - top <= page, !steps[to].breaks { to += 1 }
                if to < steps.count, !steps[to].breaks {
                    var back = to
                    while back > from + 1, to - back < 4, steps[back - 1].holds { back -= 1 }
                    if back > from + 1 || !steps[from].holds, !steps[back - 1].holds { to = max(from + 1, back) }
                }
                pages.append(Page(lines: steps[from].lines.lowerBound..<steps[to - 1].lines.upperBound, top: top, height: steps[to - 1].bottom - top))
                from = to
            }
        }
        if pages.isEmpty { pages = [Page(lines: 0..<lines.count, top: 0, height: y)] }
        if !d.pictures.isEmpty {
            var n = 0
            for z in lines {
                while n < d.pictures.count, d.pictures[n].at < z.a { n += 1 }
                while n < d.pictures.count, d.pictures[n].at < z.b {
                    if let r = Self.run(z.line, at: d.pictures[n].at - Self.origin(z)) { spots.append(Spot(picture: d.pictures[n], frame: CGRect(x: z.x + r.0, y: z.top + z.base - r.2, width: r.1, height: r.2))) }
                    n += 1
                }
            }
        }
        (self.lines, self.pages, self.height, self.spots) = (lines, pages, y, spots)
    }

    private static func delegate(_ w: Double, _ h: Double) -> CTRunDelegate {
        final class Size { let w: Double, h: Double; init(_ w: Double, _ h: Double) { (self.w, self.h) = (w, h) } }
        var c = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { Unmanaged<AnyObject>.fromOpaque($0).release() },
                                       getAscent: { p -> CGFloat in Unmanaged<Size>.fromOpaque(p).takeUnretainedValue().h }, getDescent: { _ -> CGFloat in 0 }, getWidth: { p -> CGFloat in Unmanaged<Size>.fromOpaque(p).takeUnretainedValue().w })
        return CTRunDelegateCreate(&c, Unmanaged.passRetained(Size(w, h)).toOpaque())!
    }
    /// A line counts its letters from the beginning of its paragraph; so far that is from the text.
    private static func origin(_ z: Line) -> Int { z.a - CTLineGetStringRange(z.line).location }
    private static func run(_ l: CTLine, at n: Int) -> (Double, Double, Double)? {
        for r in CTLineGetGlyphRuns(l) as! [CTRun] {
            let s = CTRunGetStringRange(r)
            guard s.location <= n, n < s.location + s.length else { continue }
            var up: CGFloat = 0
            let w = CTRunGetTypographicBounds(r, CFRange(location: 0, length: 0), &up, nil, nil)
            var at = CGPoint.zero
            CTRunGetPositions(r, CFRange(location: 0, length: 1), &at)
            return (at.x, w, up)
        }
        return nil
    }

    // MARK: Asking

    /// The page with this letter.
    public func page(of at: Int) -> Int {
        var a = 0, b = pages.count - 1
        while a < b { let m = (a + b + 1) / 2; if start(m) <= at { a = m } else { b = m - 1 } }
        return a
    }
    public func start(_ page: Int) -> Int { pages[page].lines.isEmpty ? 0 : lines[pages[page].lines.lowerBound].a }
    public func end(_ page: Int) -> Int { page + 1 < pages.count ? start(page + 1) : part.text.length }
    /// The line with this letter; the first one that ends behind it.
    public func line(of at: Int) -> Int? {
        guard !lines.isEmpty else { return nil }
        var a = 0, b = lines.count - 1
        while a < b { let m = (a + b) / 2; if lines[m].b > at { b = m } else { a = m + 1 } }
        return a
    }
    /// Boxes over a stretch of text, one or more for each line, within some lines.
    public func boxes(_ a: Int, _ b: Int, in some: Range<Int>? = nil) -> [CGRect] {
        guard b > a, let first = line(of: a) else { return [] }
        var out: [CGRect] = []
        for n in max(first, some?.lowerBound ?? 0)..<max(max(first, some?.lowerBound ?? 0), some?.upperBound ?? lines.count) {
            let z = lines[n]
            if z.a >= b { break }
            let x = max(a, z.a) - Self.origin(z), y = min(b, z.b) - Self.origin(z)
            guard y > x else { continue }
            func add(_ from: Double, _ to: Double) { if to > from { out.append(CGRect(x: z.x + from, y: z.top, width: to - from, height: z.height)) } }
            if !z.isMixed { add(CTLineGetOffsetForStringIndex(z.line, x, nil), min(CTLineGetOffsetForStringIndex(z.line, y, nil), max(0, z.width - (y == z.b - Self.origin(z) ? CTLineGetTrailingWhitespaceWidth(z.line) : 0)))); continue }
            var parts: [(Double, Double)] = []
            for r in CTLineGetGlyphRuns(z.line) as! [CTRun] {
                let s = CTRunGetStringRange(r), count = CTRunGetGlyphCount(r)
                guard count > 0, s.location < y, s.location + s.length > x else { continue }
                var at = [CGPoint](repeating: .zero, count: count), wide = [CGSize](repeating: .zero, count: count), which = [CFIndex](repeating: 0, count: count)
                CTRunGetPositions(r, CFRange(), &at); CTRunGetAdvances(r, CFRange(), &wide); CTRunGetStringIndices(r, CFRange(), &which)
                var lo = Double.infinity, hi = -Double.infinity
                // A sign made of several letters belongs to the first of them
                let isIn = which.contains { x <= $0 && $0 < y }
                for g in 0..<count where (x <= which[g] && which[g] < y) || (!isIn && which[g] < x) { lo = min(lo, at[g].x); hi = max(hi, at[g].x + wide[g].width) }
                if hi > lo { parts.append((lo, hi)) }
            }
            parts.sort { $0.0 < $1.0 }
            var last: (Double, Double)?
            for p in parts { if let l = last, p.0 <= l.1 + 0.5 { last = (l.0, max(l.1, p.1)) } else { if let l = last { add(l.0, l.1) }; last = p } }
            if let l = last { add(l.0, l.1) }
        }
        return out
    }
    /// The letter at a point. Nil when nothing is there; with `isNear` the nearest one.
    public func letter(at p: CGPoint, in some: Range<Int>, isNear: Bool) -> Int? {
        var best: (Double, Int)?
        for n in some {
            let z = lines[n], dy = max(z.top - p.y, p.y - z.top - z.height, 0), dx = max(z.from - p.x, p.x - z.from - z.room, 0), far = dy * 1_000 + dx
            if best.map({ far < $0.0 }) ?? true { best = (far, n) }
        }
        guard let (far, n) = best else { return nil }
        let z = lines[n], x = p.x - z.x
        if !isNear, far > 0 || x < 0 || x > z.width { return nil }
        var i = CTLineGetStringIndexForPosition(z.line, CGPoint(x: x, y: 0))
        if i == kCFNotFound { i = 0 }
        i += Self.origin(z)
        if !isNear, i > z.a, !z.isMixed, CTLineGetOffsetForStringIndex(z.line, i - Self.origin(z), nil) > x { i -= 1 }
        guard isNear else { return min(max(z.a, i), max(z.a, z.b - 1)) }
        // Behind the last letter of a line; the space or the end of the paragraph there is not meant
        var end = z.b
        while end > z.a, [32, 10, 0x2028].contains(part.text.character(at: end - 1)) { end -= 1 }
        return min(max(z.a, i), end)
    }

    // MARK: Drawing

    public struct Inks { public var text: CGColor, link: CGColor; public init(text: CGColor, link: CGColor) { (self.text, self.link) = (text, link) } }
    /// Draws lines into a context whose top is up and whose origin is that of the part.
    public func draw(_ some: Range<Int>, _ c: CGContext, _ inks: Inks) {
        for z in lines[some] {
            func at(_ x: Double, _ body: () -> Void) {
                c.saveGState()
                c.translateBy(x: x, y: z.top + z.base)
                c.scaleBy(x: 1, y: -1)
                c.textMatrix = .identity
                c.textPosition = .zero
                body()
                c.restoreGState()
            }
            c.setFillColor(inks.text)
            if let m = z.marker { at(m.x) { CTLineDraw(m.line, c) } }
            at(z.x) {
                for r in CTLineGetGlyphRuns(z.line) as! [CTRun] {
                    let a = CTRunGetAttributes(r) as! [NSAttributedString.Key: Any], isLink = a[Self.field] != nil
                    c.setFillColor(isLink ? inks.link : inks.text)
                    // Letters that stand upright in turned lines have a matrix of their own
                    c.textMatrix = CTRunGetTextMatrix(r)
                    c.textPosition = .zero
                    CTRunDraw(r, c, CFRange())
                    c.textMatrix = .identity
                    c.textPosition = .zero
                    if isLink || a[Self.lineUnder] != nil || a[Self.lineThrough] != nil, CTRunGetGlyphCount(r) > 0 {
                        var from = CGPoint.zero
                        CTRunGetPositions(r, CFRange(location: 0, length: 1), &from)
                        let w = CTRunGetTypographicBounds(r, CFRange(), nil, nil, nil), thick = max(0.6, unit / 20)
                        if a[Self.lineThrough] != nil { c.fill(CGRect(x: from.x, y: unit * 0.28, width: w, height: thick)) }
                        if a[Self.lineUnder] != nil || (isLink && a[.init(kCTBaselineOffsetAttributeName as String)] == nil) { c.fill(CGRect(x: from.x, y: -unit * 0.14, width: w, height: isLink ? thick * 0.7 : thick)) }
                    }
                }
            }
        }
    }
}
