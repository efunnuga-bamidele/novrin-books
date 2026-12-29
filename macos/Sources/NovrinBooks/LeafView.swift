import AppKit
import BooksCore
import SwiftUI

/// The colours of the paper.
struct Paper {
    let back: NSColor, ink: NSColor, link: NSColor, choice: NSColor, mark: Double, isDark: Bool
    static func of(_ p: Look.Paper) -> Paper {
        func c(_ h: UInt32) -> NSColor { NSColor(srgbRed: Double(h >> 16) / 255, green: Double(h >> 8 & 0xFF) / 255, blue: Double(h & 0xFF) / 255, alpha: 1) }
        return switch p {
        case .light: Paper(back: c(0xFCFBF8), ink: c(0x1F1B2E), link: c(0x2D49BD), choice: c(0xB9CBFF), mark: 0.6, isDark: false)
        case .sepia: Paper(back: c(0xF4E9D3), ink: c(0x3E2E1C), link: c(0x7A3E0E), choice: c(0xD9C49A), mark: 0.6, isDark: false)
        case .dark: Paper(back: c(0x15151D), ink: c(0xD4D2DC), link: c(0x9DB4FF), choice: c(0x3A4678), mark: 0.36, isDark: true)
        }
    }
}
extension Colour {
    var paint: NSColor {
        let h: UInt32 = switch self { case .yellow: 0xFFD84D; case .green: 0x8FE07A; case .blue: 0x7CC4FF; case .pink: 0xFF9CC2; case .violet: 0xC3A6FF }
        return NSColor(srgbRed: Double(h >> 16) / 255, green: Double(h >> 8 & 0xFF) / 255, blue: Double(h & 0xFF) / 255, alpha: 1)
    }
}
/// Between the numbers of a page and those of the paper. Vertical text is turned.
extension Leaf {
    func out(_ r: CGRect) -> CGRect {
        guard case .text(let f, let p) = body else { return CGRect(x: frame.minX + r.minX * frame.width, y: frame.minY + r.minY * frame.height, width: r.width * frame.width, height: r.height * frame.height) }
        if f.isVertical { return CGRect(x: frame.maxX - (r.maxY - p.top), y: frame.minY + r.minX, width: r.height, height: r.width) }
        return r.offsetBy(dx: frame.minX, dy: frame.minY - p.top)
    }
    func into(_ q: CGPoint) -> CGPoint {
        guard case .text(let f, let p) = body else { return CGPoint(x: (q.x - frame.minX) / frame.width, y: (q.y - frame.minY) / frame.height) }
        if f.isVertical { return CGPoint(x: q.y - frame.minY, y: frame.maxX - q.x + p.top) }
        return CGPoint(x: q.x - frame.minX, y: q.y - frame.minY + p.top)
    }
}

/// The paper: pages of a book, drawn letter by letter. Nothing in a book runs here; it is only text, places and dots.
final class LeafView: NSView {
    weak var reader: ReaderModel?
    private var strokes = -1, stands = -1
    private(set) var isMoving = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var away = 0
    /// The keys belong to the page when the book opens, when a panel, a card or a note is put away, and whenever nothing else has them.
    func takeKeys(isNew: Bool = false) {
        guard let r = reader else { return }
        let n = (r.panel == nil ? 1 : 0) + (r.card == nil ? 1 : 0) + (r.note == nil ? 1 : 0), isFree = isNew || n > away
        away = n
        Task { [weak self] in
            guard let self, let w = window, w.attachedSheet == nil, self.reader?.note == nil else { return }
            let f = w.firstResponder
            if isFree || f == nil || f === w { if f !== self { w.makeFirstResponder(self) } }
        }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { takeKeys(isNew: true) } }
    override var isOpaque: Bool { true }
    private var scale: Double { Double(window?.backingScaleFactor ?? 2) }

    func update() {
        guard let r = reader else { return }
        // A shorter paper moves the view under it; that is not the user scrolling
        if frame.size != r.paper { isMoving = true; setFrameSize(r.paper); isMoving = false }
        if stands != r.stands, let clip = enclosingScrollView?.contentView {
            stands = r.stands
            isMoving = true
            clip.scroll(to: NSPoint(x: max(0, (r.paper.width - r.area.width) / 2), y: r.stand))
            enclosingScrollView?.reflectScrolledClipView(clip)
            isMoving = false
            window?.invalidateCursorRects(for: self)
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
        if strokes != r.strokes { strokes = r.strokes; needsDisplay = true }
    }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        guard let r = reader, let c = NSGraphicsContext.current?.cgContext else { return }
        let p = Paper.of(r.look.paper)
        c.setFillColor(p.back.cgColor)
        c.fill(dirty)
        for l in r.leaves where l.frame.insetBy(dx: -60, dy: -10).intersects(dirty) {
            c.saveGState()
            if case .text(let f, let page) = l.body { draw(f, page, l, r, p, dirty, c) } else { sheet(l, r, p, c) }
            c.restoreGState()
        }
    }
    private func tints(_ r: ReaderModel, _ part: Int, _ p: Paper) -> [(Int, Int, NSColor)] {
        var out = r.marks(in: part).compactMap { m in m.colour.map { (m.start, m.end, $0.paint.withAlphaComponent(p.mark)) } }
        if let s = r.shown, s.part == part { out.append((s.a, s.b, NSColor.orange.withAlphaComponent(p.isDark ? 0.5 : 0.35))) }
        if let s = r.spoken, s.part == part { out.append((s.a, s.b, p.link.withAlphaComponent(0.2))) }
        if let s = r.chosen, s.part == part { out.append((s.a, s.b, p.choice)) }
        return out
    }
    private func draw(_ f: Flow, _ page: Flow.Page, _ l: Leaf, _ r: ReaderModel, _ p: Paper, _ dirty: NSRect, _ c: CGContext) {
        var some = page.lines
        if !f.isVertical, page.height > l.frame.height + 1 || !r.isPaged {
            // Of a long roll only what is asked for
            let a = dirty.minY - l.frame.minY + page.top - 80, b = dirty.maxY - l.frame.minY + page.top + 80
            let from = f.lines[some].firstIndex { $0.top + $0.height >= a } ?? some.upperBound, to = f.lines[from..<some.upperBound].firstIndex { $0.top > b } ?? some.upperBound
            some = from..<to
        }
        guard !some.isEmpty else { return }
        let a = f.lines[some.lowerBound].a, b = f.lines[some.upperBound - 1].b
        for (x, y, colour) in tints(r, l.part, p) where y > a && x < b {
            c.setFillColor(colour.cgColor)
            for q in f.boxes(x, y, in: some) { c.addPath(CGPath(roundedRect: l.out(q).insetBy(dx: f.isVertical ? 2 : -1, dy: f.isVertical ? -1 : 2), cornerWidth: min(3, q.width / 2), cornerHeight: min(3, q.width / 2), transform: nil)); c.fillPath() }
        }
        c.saveGState()
        if f.isVertical { c.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: l.frame.maxX + page.top, ty: l.frame.minY)) } else { c.translateBy(x: l.frame.minX, y: l.frame.minY - page.top) }
        f.draw(some, c, .init(text: p.ink.cgColor, link: p.link.cgColor))
        c.restoreGState()
        for s in f.spots where s.picture.at >= a && s.picture.at < b {
            let q = l.out(s.frame)
            if let i = r.picture(s.picture.name) { paint(i, q, c, dim: p.isDark ? 0.88 : 1) } else {
                c.setFillColor(p.ink.withAlphaComponent(0.07).cgColor); c.fill(q)
                if r.missing.contains("1600 " + s.picture.name), q.width > 60 { words(s.picture.alt.isEmpty ? "This picture cannot be shown" : s.picture.alt, q.insetBy(dx: 8, dy: 8), p.ink.withAlphaComponent(0.6)) }
            }
        }
        // A sign beside words with a note
        for m in r.marks(in: l.part) where !m.note.isEmpty && m.end > a && m.end <= b { if let q = f.boxes(max(m.start, m.end - 1), m.end, in: some).last { sign(l, q, f.isVertical, m.colour ?? .yellow, p) } }
    }
    private func sign(_ l: Leaf, _ q: CGRect, _ isVertical: Bool, _ colour: Colour, _ p: Paper) {
        let v = l.out(q), at = isVertical ? NSRect(x: v.midX - 6, y: l.frame.maxY + 6, width: 12, height: 12) : NSRect(x: l.frame.maxX + 8, y: v.midY - 6, width: 12, height: 12)
        let t = NSBezierPath(roundedRect: at, xRadius: 3, yRadius: 3)
        colour.paint.setFill(); t.fill()
        p.ink.withAlphaComponent(0.5).setStroke(); t.lineWidth = 0.8; t.stroke()
        for k in 0..<2 { let y = at.minY + 4.5 + Double(k) * 3.2; NSBezierPath.strokeLine(from: NSPoint(x: at.minX + 3, y: y), to: NSPoint(x: at.maxX - 3, y: y)) }
    }
    private func words(_ s: String, _ q: NSRect, _ colour: NSColor) { (s as NSString).draw(in: q, withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: colour]) }
    private func paint(_ i: CGImage, _ q: CGRect, _ c: CGContext, dim: Double = 1) {
        c.saveGState()
        c.interpolationQuality = .high
        c.setAlpha(dim)
        c.translateBy(x: q.minX, y: q.maxY); c.scaleBy(x: 1, y: -1)
        c.draw(i, in: CGRect(origin: .zero, size: q.size))
        c.restoreGState()
    }
    private func sheet(_ l: Leaf, _ r: ReaderModel, _ p: Paper, _ c: CGContext) {
        c.setFillColor(p.ink.withAlphaComponent(0.12).cgColor); c.fill(l.frame.insetBy(dx: -1, dy: -1))
        c.setFillColor(.white); c.fill(l.frame)
        guard let d = r.sheet(l.part, width: Int(l.frame.width * scale)) else {
            words(r.badSheets.contains(l.part) ? "This page cannot be shown." : "", l.frame.insetBy(dx: 20, dy: 20), .darkGray)
            return
        }
        paint(d.image, l.frame, c)
        // The sheet has its own ink, so colours lie over it like a marker
        c.setBlendMode(.multiply)
        for (x, y, colour) in tints(r, l.part, .of(.light)) { c.setFillColor(colour.cgColor); for q in Self.rows(d, x, y) { c.fill(l.out(q)) } }
        c.setBlendMode(.normal)
        switch r.look.paper {
        case .light: break
        case .sepia: c.setBlendMode(.multiply); c.setFillColor(p.back.cgColor); c.fill(l.frame); c.setBlendMode(.normal)
        case .dark: c.setFillColor(NSColor.black.withAlphaComponent(0.25).cgColor); c.fill(l.frame)
        }
        for m in r.marks(in: l.part) where !m.note.isEmpty { if let q = Self.rows(d, m.start, m.end).last { let v = l.out(q); sign(Leaf(part: l.part, body: .sheet, frame: l.frame.insetBy(dx: 20, dy: 0)), CGRect(x: 0, y: (v.minY - l.frame.minY) / l.frame.height, width: 0, height: v.height / l.frame.height), false, m.colour ?? .yellow, .of(.light)) } }
    }
    /// The boxes of letters, joined to one for each line.
    static func rows(_ d: Drawing, _ a: Int, _ b: Int) -> [CGRect] {
        var out: [CGRect] = []
        for k in max(0, a)..<max(max(0, a), min(b, d.boxes.count)) {
            let q = d.boxes[k]
            guard q.height > 0 else { continue }
            if let l = out.last, q.midY > l.minY, q.midY < l.maxY, q.minX < l.maxX + 0.08, q.maxX > l.minX - 0.02 { out[out.count - 1] = l.union(q) } else { out.append(q) }
        }
        return out
    }

    // MARK: Finding

    private func leaf(at q: CGPoint, isNear: Bool = false) -> Leaf? {
        guard let r = reader else { return nil }
        if let l = r.leaves.first(where: { $0.frame.contains(q) }) { return l }
        func far(_ l: Leaf) -> Double { max(l.frame.minX - q.x, q.x - l.frame.maxX, 0) + max(l.frame.minY - q.y, q.y - l.frame.maxY, 0) }
        return isNear ? r.leaves.min { far($0) < far($1) } : nil
    }
    /// The letter at a point of the paper.
    func letter(_ l: Leaf, _ q: CGPoint, isNear: Bool) -> Int? {
        let i = l.into(q)
        if case .text(let f, let p) = l.body { return f.letter(at: i, in: p.lines, isNear: isNear) }
        guard let d = reader?.sheets[l.part] else { return nil }
        // Lines may overlap a little: then the nearer one
        if !isNear { return d.boxes.indices.filter { d.boxes[$0].contains(i) }.min { abs(d.boxes[$0].midY - i.y) < abs(d.boxes[$1].midY - i.y) } }
        guard let t = (try? reader?.form.part(l.part))?.text, t.length == d.boxes.count else { return nil }
        var best: (Double, Int)?
        for (k, b) in d.boxes.enumerated() where b.height > 0 {
            let dy = max(b.minY - i.y, i.y - b.maxY, 0), dx = max(b.minX - i.x, i.x - b.maxX, 0), far = dy * 20 + dx + abs(b.midY - i.y) * 0.01
            if best.map({ far < $0.0 }) ?? true { best = (far, k) }
        }
        return best.map { _, k in
            // Before or after the whole sign; Hebrew and Arabic run to the left
            let s = t.rangeOfComposedCharacterSequence(at: k), isLeftward = (0x590...0x8FF).contains(t.character(at: k)) || (0xFB1D...0xFEFC).contains(t.character(at: k))
            return (i.x > d.boxes[k].midX) != isLeftward ? NSMaxRange(s) : s.location
        }
    }
    /// Boxes over words, on the paper.
    func boxes(_ part: Int, _ a: Int, _ b: Int) -> [CGRect] {
        guard let r = reader else { return [] }
        return r.leaves.filter { $0.part == part }.flatMap { l in
            if case .text(let f, let p) = l.body { return f.boxes(a, b, in: p.lines).map(l.out) }
            return (r.sheets[part].map { Self.rows($0, a, b) } ?? []).map(l.out)
        }
    }
    /// The same in the numbers of the reading area.
    private func box(_ part: Int, _ a: Int, _ b: Int) -> CGRect {
        let all = boxes(part, a, b).filter { $0.intersects(visibleRect) }, u = all.dropFirst().reduce(all.first ?? visibleRect) { $0.union($1) }
        return u.offsetBy(dx: -visibleRect.minX, dy: -visibleRect.minY)
    }
    private func link(_ l: Leaf, _ q: CGPoint) -> (Link, CGRect)? {
        if case .text = l.body {
            guard let n = letter(l, q, isNear: false), let k = (try? reader?.form.part(l.part))??.link(at: n) else { return nil }
            return (k, box(l.part, k.a, k.b))
        }
        let i = l.into(q)
        guard let s = reader?.sheets[l.part]?.spots.first(where: { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h).contains(i) }) else { return nil }
        let to = s.to.flatMap { reader?.form.head.parts.indices.contains($0.part) == true ? $0 : nil }
        guard s.web != nil || to != nil else { return nil }
        return (Link(to: to, web: s.web), l.out(CGRect(x: s.x, y: s.y, width: s.w, height: s.h)).offsetBy(dx: -visibleRect.minX, dy: -visibleRect.minY))
    }
    private func picture(_ l: Leaf, _ q: CGPoint) -> Picture? {
        guard case .text(let f, let p) = l.body else { return nil }
        let i = l.into(q)
        return f.spots.first { $0.frame.contains(i) && i.y >= p.top && i.y <= p.top + p.height }?.picture
    }

    // MARK: The mouse

    private var anchor: (part: Int, a: Int, b: Int)?, wasDragged = false, by = 1
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); down(convert(e.locationInWindow, from: nil), clicks: e.clickCount, isLonger: e.modifierFlags.contains(.shift)) }
    override func mouseDragged(with e: NSEvent) { drag(convert(e.locationInWindow, from: nil)); autoscroll(with: e) }
    override func mouseUp(with e: NSEvent) { up(convert(e.locationInWindow, from: nil), clicks: e.clickCount) }

    private func unit(_ part: Int, _ n: Int, _ by: Int) -> (Int, Int) {
        guard let t = (try? reader?.form.part(part))??.text, t.length > 0 else { return (0, 0) }
        let n = min(max(0, n), t.length - 1)
        if by == 1 { return (n, n) }
        if by == 2 { let r = NSAttributedString(string: t as String).doubleClick(at: n); return (r.location, r.location + r.length) }
        let r = t.paragraphRange(for: NSRange(location: n, length: 0))
        var b = r.location + r.length
        while b > r.location, t.character(at: b - 1) == 10 { b -= 1 }
        return (r.location, b)
    }
    func down(_ q: CGPoint, clicks: Int, isLonger: Bool = false) {
        guard let r = reader else { return }
        wasDragged = false
        by = min(3, max(1, clicks))
        let hadCard = r.card != nil || r.chosen != nil
        if isLonger, let c = r.chosen, let l = leaf(at: q, isNear: true), l.part == c.part, let n = letter(l, q, isNear: true) { anchor = (c.part, c.a, c.a); r.choose(c.part, min(c.a, n), max(c.a, n)); wasDragged = true; return }
        guard let l = leaf(at: q, isNear: by > 1), let n = letter(l, q, isNear: true) else { anchor = nil; if by == 1 { r.unchoose() }; swallowed = hadCard; return }
        let u = unit(l.part, by == 1 ? n : letter(l, q, isNear: false) ?? n, by)
        anchor = by == 1 ? (l.part, n, n) : (l.part, u.0, u.1)
        swallowed = hadCard
        r.unchoose()
        if by > 1 { r.choose(l.part, u.0, u.1) }
    }
    /// The click only closed something.
    private var swallowed = false
    func drag(_ q: CGPoint) {
        guard let r = reader, let s = anchor, let l = leaf(at: q, isNear: true), l.part == s.part, let n = letter(l, q, isNear: true) else { return }
        wasDragged = true
        let u = by == 1 ? (n, n) : unit(s.part, n, by)
        r.choose(s.part, min(s.a, u.0), max(s.b, u.1))
    }
    func up(_ q: CGPoint, clicks: Int) {
        guard let r = reader else { return }
        defer { anchor = nil }
        if let c = r.chosen { r.card = .chosen(box: box(c.part, c.a, c.b)); return }
        guard clicks == 1, !wasDragged else { return }
        if let l = leaf(at: q) {
            if let (k, b) = link(l, q) { r.follow(k, box: b); return }
            if let p = picture(l, q) { r.enlarge(p); return }
            if let n = letter(l, q, isNear: false), let m = r.mark(at: n, in: l.part) { r.card = .mark(m, box: box(l.part, m.start, m.end)); return }
        }
        // The edges of the paper turn the page
        guard r.isPaged, !swallowed else { return }
        let x = q.x - visibleRect.minX, w = visibleRect.width, side = max(40, (r.leaves.map(\.frame.minX).min() ?? 0) - visibleRect.minX - 6)
        if x < side { r.isRTL ? r.next() : r.previous() } else if x > w - side { r.isRTL ? r.previous() : r.next() }
    }
    override func resetCursorRects() {
        guard let r = reader else { return }
        for l in r.leaves {
            addCursorRect(l.frame.intersection(visibleRect), cursor: .iBeam)
            guard case .text(let f, let p) = l.body, let part = try? r.form.part(l.part) else {
                for s in r.sheets[l.part]?.spots ?? [] { addCursorRect(l.out(CGRect(x: s.x, y: s.y, width: s.w, height: s.h)).intersection(visibleRect), cursor: .pointingHand) }
                continue
            }
            for s in f.spots where s.frame.minY >= p.top - 1 && s.frame.maxY <= p.top + p.height + 1 { addCursorRect(l.out(s.frame).intersection(visibleRect), cursor: .pointingHand) }
            guard !p.lines.isEmpty else { continue }
            let a = f.lines[p.lines.lowerBound].a, b = f.lines[p.lines.upperBound - 1].b
            for k in part.data.links.lazy.filter({ $0.b > a && $0.a < b }).prefix(500) { for q in f.boxes(k.a, k.b, in: p.lines) { let v = l.out(q).intersection(visibleRect); if !v.isEmpty { addCursorRect(v, cursor: .pointingHand) } } }
        }
    }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        guard let r = reader, e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: e); return }
        let clip = enclosingScrollView?.contentView
        func roll(_ by: Double) {
            guard let clip else { return }
            let y = clip.bounds.minY, most = max(0, frame.height - clip.bounds.height), to = min(most, max(0, y + by))
            if abs(to - y) < 1 { by > 0 ? r.next() : r.previous(isEnd: true); return }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: to))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
        let page = (clip?.bounds.height ?? 600) - 60, isRoll = frame.height > (clip?.bounds.height ?? 0) + 1
        switch e.keyCode {
        case 124: r.isRTL ? r.previous() : r.next()
        case 123: r.isRTL ? r.next() : r.previous()
        case 125: isRoll ? roll(50) : r.next()
        case 126: isRoll ? roll(-50) : r.previous()
        case 121: isRoll ? roll(page) : r.next()
        case 49 where !e.modifierFlags.contains(.shift): isRoll ? roll(page) : r.next()
        case 116, 49: isRoll ? roll(-page) : r.previous()
        case 115: r.jump(to: r.form.start)
        case 119: r.jump(to: Place(r.form.head.parts.count - 1, r.form.head.parts.last!.length))
        case 53: if r.large != nil { r.enlarge(nil) } else if r.card != nil || r.chosen != nil { r.unchoose() } else if r.panel != nil { r.panel = nil } else { super.keyDown(with: e) }
        default: super.keyDown(with: e)
        }
    }
    @objc func copy(_ sender: Any?) { reader?.copy() }

    // MARK: VoiceOver

    private func following(_ part: Int, _ k: Link) -> () -> Void { { [weak self] in MainActor.assumeIsolated { if let self { self.reader?.follow(k, box: self.box(part, k.a, k.b)) } } } }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        guard let r = reader, let w = window else { return [] }
        func seen(_ q: CGRect) -> NSRect { w.convertToScreen(convert(q, to: nil)) }
        return r.leaves.flatMap { [weak self] l -> [Any] in
            guard let self else { return [] }
            guard let p = try? r.form.part(l.part) else { return [] }
            var a = 0, b = p.text.length
            if case .text(let f, let page) = l.body { if page.lines.isEmpty { return [] }; a = f.lines[page.lines.lowerBound].a; b = f.lines[page.lines.upperBound - 1].b }
            let t = NSAccessibilityElement.element(withRole: .staticText, frame: seen(l.frame), label: nil, parent: self) as! NSAccessibilityElement
            var s = p.words(a, b)
            for q in p.data.pictures.reversed() where q.at >= a && q.at < b { s = (s as NSString).replacingCharacters(in: NSRange(location: q.at - a, length: 1), with: q.alt.isEmpty ? "Picture. " : "Picture: \(q.alt). ") }
            t.setAccessibilityValue(s)
            return [t] + p.data.links.lazy.filter { $0.b > a && $0.a < b }.prefix(200).map { k in
                let q = self.boxes(l.part, k.a, k.b).first ?? l.frame
                let e = LinkElement()
                e.setAccessibilityRole(.link); e.setAccessibilityFrame(seen(q)); e.setAccessibilityParent(self); e.setAccessibilityLabel(p.words(k.a, k.b).flat)
                e.go = self.following(l.part, k)
                return e
            }
        }
    }
}
private final class LinkElement: NSAccessibilityElement {
    var go: () -> Void = {}
    override func accessibilityPerformPress() -> Bool { go(); return true }
}

/// Holds the paper, and turns pages where there is nothing to scroll.
final class LeafScroll: NSScrollView {
    weak var reader: ReaderModel?
    private var pulled = 0.0, isSpent = false
    override func scrollWheel(with e: NSEvent) {
        guard let r = reader, let d = documentView else { return super.scrollWheel(with: e) }
        if e.phase == .began { pulled = 0; isSpent = false; return super.scrollWheel(with: e) }
        let isRoll = d.frame.height > contentView.bounds.height + 1
        let isAcross = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), k = e.hasPreciseScrollingDeltas ? 1.0 : 40
        let y = contentView.bounds.minY, atTop = y <= 0.5, atBottom = y >= d.frame.height - contentView.bounds.height - 0.5
        let by = isAcross ? (r.isPaged ? e.scrollingDeltaX * (r.isRTL ? -1 : 1) : 0) : e.scrollingDeltaY
        // One pull turns one page, however long it glides on
        let mayTurn = isRoll ? !isAcross && ((atBottom && by < 0) || (atTop && by > 0)) : true
        guard mayTurn, by != 0 else { if isRoll { pulled = 0 }; return super.scrollWheel(with: e) }
        if e.momentumPhase != [] || isSpent { return }
        pulled += by * k
        if abs(pulled) > (isRoll ? 140 : 50) {
            let isOn = pulled < 0
            pulled = 0
            isSpent = e.phase != []
            isOn ? r.next() : r.previous(isEnd: true)
        }
    }
}

struct LeafArea: NSViewRepresentable {
    let reader: ReaderModel
    func makeNSView(context: Context) -> LeafScroll {
        let s = LeafScroll(), v = LeafView()
        s.reader = reader; v.reader = reader
        s.documentView = v
        s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        s.verticalScrollElasticity = .none; s.horizontalScrollElasticity = .none
        s.automaticallyAdjustsContentInsets = false
        s.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Watch.moved), name: NSView.boundsDidChangeNotification, object: s.contentView)
        context.coordinator.view = v
        return s
    }
    func updateNSView(_ s: LeafScroll, context: Context) {
        // Asked for, so that a change of either brings us here
        _ = (reader.strokes, reader.stands, reader.look, reader.panel, reader.card, reader.note?.id)
        s.reader = reader
        let v = s.documentView as! LeafView
        v.reader = reader
        s.backgroundColor = Paper.of(reader.look.paper).back
        s.scrollerKnobStyle = reader.look.paper == .dark ? .light : .dark
        v.update()
        v.takeKeys()
    }
    func makeCoordinator() -> Watch { Watch() }
    @MainActor final class Watch: NSObject {
        weak var view: LeafView?
        @objc func moved() {
            guard let v = view, !v.isMoving, let r = v.reader, let c = v.enclosingScrollView?.contentView, r.paper.height > r.area.height + 1, v.frame.size == r.paper, abs(c.bounds.height - r.area.height) < 1 else { return }
            r.scrolled(to: c.bounds.minY, isBottom: c.bounds.minY >= v.frame.height - c.bounds.height - 1)
        }
    }
}
