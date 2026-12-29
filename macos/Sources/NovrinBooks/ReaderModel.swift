import AppKit
import BooksCore
import CoreServices
import SwiftUI

/// What stands where on the paper: a page of text, or a sheet of a PDF.
struct Leaf {
    enum Body { case text(Flow, Flow.Page), sheet }
    let part: Int, body: Body, frame: CGRect
}
/// A small card over the page. `box` is where it belongs, in the numbers of the reading area.
enum Card {
    case chosen(box: CGRect), mark(Mark, box: CGRect), note(String, to: Place, box: CGRect), word(String, String, box: CGRect), web(String, box: CGRect)
    var box: CGRect { switch self { case .chosen(let b), .mark(_, let b), .note(_, _, let b), .word(_, _, let b), .web(_, let b): b } }
}
enum Panel: String { case contents, marks, search }

/// The open book: where the user is, what is on the page, and what they do with it.
@MainActor @Observable final class ReaderModel {
    @ObservationIgnored let model: BooksModel
    private(set) var book: Book
    @ObservationIgnored let form: Form
    /// The first letter the user came to. Changes only when they move, never with the look.
    private(set) var place: Place
    private(set) var marks: [Mark]
    private(set) var back: [Place] = []
    var panel: Panel? { didSet { if oldValue == .marks, panel != .marks { flushNote() } } }
    var showsLook = false
    var card: Card?
    /// A picture seen large.
    private(set) var large: (name: String, alt: String)?
    private(set) var chosen: (part: Int, a: Int, b: Int)?
    /// Words that were jumped to, until the next move.
    private(set) var shown: (part: Int, a: Int, b: Int)?
    private(set) var spoken: (part: Int, a: Int, b: Int)?
    /// Goes up when the paper must be drawn again.
    private(set) var strokes = 0
    /// Goes up when the paper must also stand at `place` again.
    private(set) var stands = 0
    private(set) var leaves: [Leaf] = []
    private(set) var paper = CGSize.zero
    /// The last letter that can be seen, for scrolling.
    private(set) var seenEnd: Place
    private(set) var isAtEnd = false
    /// Nothing more to scroll in this part.
    var isAtPartEnd: Bool { seenEnd.at >= form.head.parts[seenEnd.part].length }

    @ObservationIgnored private(set) var area = CGSize.zero
    @ObservationIgnored private var flows: [Int: Flow] = [:]
    @ObservationIgnored private var setup = ""
    /// How far down a sheet the user is, in parts of it.
    @ObservationIgnored private(set) var depth = 0.0
    @ObservationIgnored private var since = Date.now
    @ObservationIgnored private var isClosed = false

    init(_ m: BooksModel, _ b: Book, _ f: Form, at p: Place, marks: [Mark]) { (model, book, form, place, seenEnd, self.marks) = (m, b, f, p, p, marks) }

    var look: Look { model.look }
    var isFixed: Bool { form.head.isFixed }
    var isVertical: Bool { form.head.isVertical }
    /// Pages are turned from right to left.
    var isRTL: Bool { form.head.isRTL }
    var isPaged: Bool { isVertical || !look.scrolls }
    var mayCopy: Bool { form.head.mayCopy }

    // MARK: Laying out

    func resize(_ s: CGSize) { if s != area, s.width > 50, s.height > 50 { area = s; arrange() } }
    /// The height left for text.
    private var high: Double { area.height - 2 * edge }
    private var edge: Double { isFixed ? 12 : 26 }
    private var side: Double { min(area.width * 0.25, 28 + 44 * look.margin) }
    private var gap: Double { max(30, 60 * look.margin) }
    private var isWide: Bool {
        guard isPaged, !isVertical, !(isFixed && look.zoom > 1) else { return false }
        switch look.columns {
        case .one: return false
        case .two: return true
        case .auto: return isFixed ? area.width > area.height * 1.45 : area.width - 2 * side - gap > look.size * 50
        }
    }
    private var columns: Int { isWide ? 2 : 1 }
    private var column: Double {
        if isVertical { return area.width - 2 * side }
        let most = look.size * 37
        return max(120, min(most, isWide ? (area.width - 2 * side - gap) / 2 : area.width - 2 * side))
    }
    func flow(_ n: Int) -> Flow? {
        if let f = flows[n] { return f }
        guard let p = try? form.part(n) else { return nil }
        let f = isVertical ? Flow(p, look: look, width: high, height: column, isVertical: true) : Flow(p, look: look, width: column, height: isPaged ? high : nil)
        if flows.count > 8 { flows = flows.filter { abs($0.key - n) <= 3 } }
        flows[n] = f
        return f
    }
    private func spread(_ f: Flow, _ at: Int) -> Int { let p = f.page(of: at); return p - p % columns }

    /// Puts the page with `place` on the paper. The place itself stays as it is.
    func arrange() {
        guard area.width > 50 else { return }
        let now = "\(look.face) \(look.size) \(look.spacing) \(look.justifies) \(column) \(isPaged ? high : 0)"
        if now != setup { flows = [:]; setup = now }
        card = nil
        let n = place.part
        if isFixed { arrangeSheets(n) } else if flow(n) == nil {
            // Cannot happen with a checked form; if it does, the book goes on behind it
            leaves = []; paper = area; see(n, form.head.parts[n].length)
        } else if let f = flow(n) {
            if isVertical {
                let p = f.pages[f.page(of: place.at)]
                leaves = [Leaf(part: n, body: .text(f, p), frame: CGRect(x: side, y: edge, width: column, height: high))]
                paper = area
                see(n, f.end(f.page(of: place.at)))
            } else if isPaged {
                let first = spread(f, place.at), wide = column * Double(columns) + gap * Double(columns - 1), left = (area.width - wide) / 2
                leaves = (first..<min(first + columns, f.pages.count)).map { k in
                    let c = isRTL ? columns - 1 - (k - first) : k - first
                    return Leaf(part: n, body: .text(f, f.pages[k]), frame: CGRect(x: left + Double(c) * (column + gap), y: edge, width: column, height: high))
                }
                paper = area
                see(n, f.end(min(first + columns, f.pages.count) - 1))
            } else {
                leaves = [Leaf(part: n, body: .text(f, f.pages[0]), frame: CGRect(x: (area.width - column) / 2, y: edge, width: column, height: f.height))]
                paper = CGSize(width: area.width, height: max(area.height, f.height + 2 * edge + 70))
            }
        }
        if !isPaged || paper.height > area.height + 1 { stood(at: stand, isBottom: stand >= paper.height - area.height - 1) }
        stands += 1
        strokes += 1
    }
    private func arrangeSheets(_ n: Int) {
        var some = [n]
        if isWide { let a = n - n % 2; some = [a, a + 1].filter { form.head.parts.indices.contains($0) }; if isRTL { some.reverse() } }
        let sizes = some.map { shape($0) }, room = CGSize(width: area.width - 2 * 46, height: area.height - 2 * edge)
        // As large as the area allows: whole in pages, as wide as it goes in scrolling
        let wide = sizes.reduce(0) { $0 + $1.width / $1.height }
        var h = isPaged ? min(room.height, (room.width - 10 * Double(some.count - 1)) / wide) : min(room.width, 1_000) / wide
        h *= look.zoom
        let whole = h * wide + 10 * Double(some.count - 1)
        paper = CGSize(width: max(area.width, whole + 24), height: max(area.height, h + 2 * edge))
        var x = (paper.width - whole) / 2
        leaves = zip(some, sizes).map { k, s in
            let w = h * s.width / s.height
            defer { x += w + 10 }
            return Leaf(part: k, body: .sheet, frame: CGRect(x: x, y: max(edge, (paper.height - h) / 2), width: w, height: h))
        }
        let last = some.max()!
        if paper.height <= area.height + 1 { see(last, form.head.parts[last].length) }
    }
    private func see(_ part: Int, _ at: Int) { seenEnd = Place(part, at); isAtEnd = form.position(seenEnd) >= form.length }

    // MARK: Turning

    private func part(after n: Int, _ by: Int) -> Int? {
        var k = n + by
        // Empty parts are passed over; a sheet without text is still a sheet
        while form.head.parts.indices.contains(k) { if isFixed || form.head.parts[k].length > 0 { return k }; k += by }
        return nil
    }
    private func whereNext() -> Place? {
        if isFixed { let a = isWide ? place.part - place.part % 2 + 1 : place.part; return part(after: a, 1).map { Place($0, 0) } }
        guard let f = flow(place.part) else { return part(after: place.part, 1).map { Place($0, 0) } }
        if isPaged { let p = (isVertical ? f.page(of: place.at) : spread(f, place.at)) + columns; if p < f.pages.count { return Place(place.part, f.start(p)) } }
        return part(after: place.part, 1).map { Place($0, 0) }
    }
    private func whereBefore() -> Place? {
        if isFixed { let a = isWide ? place.part - place.part % 2 : place.part; guard let b = part(after: a, -1) else { return nil }; return Place(isWide ? b - b % 2 : b, 0) }
        guard let f = flow(place.part) else { return nil }
        if isPaged { let p = isVertical ? f.page(of: place.at) : spread(f, place.at); if p > 0 { return Place(place.part, f.start(max(0, p - columns))) } }
        guard let b = part(after: place.part, -1), let g = flow(b) else { return nil }
        return Place(b, isPaged ? g.start(isVertical ? g.pages.count - 1 : spread(g, g.part.text.length)) : g.start(0))
    }
    var hasNext: Bool { whereNext() != nil }
    var hasBefore: Bool { whereBefore() != nil }
    func next() {
        guard let p = whereNext() else { finish(); return }
        read()
        go(to: p)
        if spoken != nil { speakFromHere() }
        if isAtEnd, isPaged { finish() }
    }
    /// `isEnd`: scrolled backwards, so the end of the part before is what comes next.
    func previous(isEnd: Bool = false) {
        guard var p = whereBefore() else { return }
        read()
        if isEnd, !isPaged, !isFixed, let f = flow(p.part) { let y = max(0, f.height - area.height + 2 * edge); p.at = f.lines.first { $0.top >= y }?.a ?? 0 }
        go(to: p, depth: isEnd && isFixed && !isPaged ? 1 : 0)
        if spoken != nil { speakFromHere() }
    }
    private func go(to p: Place, depth d: Double = 0) {
        place = p
        depth = d
        chosen = nil
        shown = nil
        arrange()
        later()
    }
    private var pageStart: Int { if case .text(let f, let g)? = leaves.first?.body { return min(place.at, g.lines.isEmpty ? 0 : f.lines[g.lines.lowerBound].a) } else { return place.at } }
    /// Somewhere else in the book, with a way back.
    func jump(to p: Place, show length: Int = 0, isFirst: Bool = false) {
        guard form.head.parts.indices.contains(p.part) else { return }
        // What can be seen already needs no turning
        if isPaged, !isFixed, !isFirst, length > 0, p.part == place.part, p.at >= pageStart, p.at + min(length, 20) <= seenEnd.at { shown = (p.part, p.at, p.at + length); card = nil; strokes += 1; return }
        read(counts: false)
        if !isFirst, back.last != place { back.append(place); if back.count > 50 { back.removeFirst() } }
        go(to: Place(p.part, min(max(0, p.at), form.head.parts[p.part].length)), depth: isFixed ? top(p) : 0)
        if length > 0 { shown = (p.part, p.at, p.at + length); strokes += 1 }
        if spoken != nil { speakFromHere() }
    }
    func goBack() { guard let p = back.popLast() else { return }; read(counts: false); go(to: p, depth: isFixed ? top(p) : 0); if spoken != nil { speakFromHere() } }
    private func top(_ p: Place) -> Double { guard p.at > 0, let d = sheets[p.part], d.boxes.indices.contains(p.at) else { return 0 }; return max(0, d.boxes[p.at].minY - 0.05) }

    /// The paper was moved by the user, `y` down, `isBottom` when nothing more is below.
    func scrolled(to y: Double, isBottom: Bool) {
        card = nil
        guard let l = leaves.first else { return }
        if case .text(let f, _) = l.body {
            let line = f.lines.first { $0.top + $0.height * 0.5 >= y - l.frame.minY }, end = f.lines.last { $0.top + $0.height <= y + area.height - l.frame.minY }
            if let a = line?.a, a != place.at { place.at = a; shown = nil }
            see(place.part, isBottom ? f.part.text.length : end?.b ?? place.at)
        } else {
            depth = (y - l.frame.minY) / l.frame.height
            if !isWide, let d = sheets[l.part], !d.boxes.isEmpty { place.at = min(form.head.parts[l.part].length, d.boxes.firstIndex { $0.height > 0 && $0.minY >= depth } ?? 0) }
            see(leaves.map(\.part).max()!, isBottom ? form.head.parts[leaves.map(\.part).max()!].length : place.at)
        }
        if since.timeIntervalSinceNow < -20 { read() }
        if isBottom, isAtEnd { finish() }
        later()
    }
    /// The paper was put somewhere by the app: only what can be seen is new.
    private func stood(at y: Double, isBottom: Bool) {
        guard let l = leaves.first else { return }
        if case .text(let f, _) = l.body { see(place.part, isBottom ? f.part.text.length : f.lines.last { $0.top + $0.height <= y + area.height - l.frame.minY }?.b ?? place.at) } else { let n = leaves.map(\.part).max()!; see(n, isBottom ? form.head.parts[n].length : place.at) }
    }
    /// Where the paper must stand so that `place` is at its top.
    var stand: Double {
        guard paper.height > area.height + 1, let l = leaves.first else { return 0 }
        if case .text(let f, _) = l.body {
            guard place.at > 0, let n = f.line(of: place.at) else { return 0 }
            return min(paper.height - area.height, l.frame.minY + f.lines[n].top)
        }
        return depth == 0 ? 0 : min(paper.height - area.height, max(0, l.frame.minY + depth * l.frame.height))
    }

    // MARK: How far

    /// From 0 to 1, by what was seen of the book.
    var done: Double {
        if isFixed { return Double(seenEnd.part + 1) / Double(form.head.parts.count) }
        return form.length == 0 ? 0 : isAtEnd ? 1 : Double(form.position(place)) / Double(form.length)
    }
    func go(to share: Double) {
        if isFixed { jump(to: Place(min(form.head.parts.count - 1, Int(share * Double(form.head.parts.count))), 0)) } else { jump(to: form.place(Int(share * Double(form.length)))) }
    }
    private func entry(_ p: Place) -> Int? { form.head.contents.lastIndex { $0.place <= p } }
    /// Where the contents say the user is. A chapter that begins on this page counts already.
    var chapter: Int? {
        let c = form.head.contents
        if !isPaged || isFixed { return entry(place) }
        return c.lastIndex { $0.place <= place || ($0.place < seenEnd && $0.place.part == place.part && $0.place.at - place.at < 40) }
    }
    func chapterName(_ p: Place) -> String { entry(p).map { form.head.contents[$0].title } ?? "" }
    private var chapterEnd: Int {
        guard let c = chapter else { return form.length }
        let all = form.head.contents
        return all[(c + 1)...].first { $0.place > all[c].place && $0.depth <= all[c].depth }.map { form.position($0.place) } ?? form.length
    }
    static func time(_ letters: Int, _ pace: Double) -> String {
        let m = Int((Double(max(0, letters)) / pace).rounded(.up))
        return m <= 1 ? "1 minute" : m < 60 ? "\(m) minutes" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
    var timeLeft: String {
        if form.length == 0 { return "" }
        let here = form.position(isPaged ? place : seenEnd), pace = model.habits.pace
        if isAtEnd { return "The end" }
        let c = chapterEnd - here
        return "\(Self.time(c, pace)) left in the chapter"
    }
    var bookLeft: String { "\(Self.time(form.length - form.position(place), model.habits.pace)) left in the book" }

    /// Counts the time on this page: for the days, and for the pace when the page was really read.
    private func read(counts: Bool = true) {
        let s = Date.now.timeIntervalSince(since)
        since = .now
        guard s >= 3, !isAside else { return }
        // Whoever looks at one page for longer may have gone away
        try? model.keeper.library.read(min(s, 180), of: book.id)
        guard s <= 300, counts, isPaged, !isFixed else { return }
        let n = form.position(seenEnd) - form.position(place), pace = Double(n) / s * 60
        guard n > 300, pace > 150, pace < 5_000 else { return }
        var h = model.habits
        h.pace = h.pace * 0.9 + pace * 0.1
        model.set(habits: h)
    }
    /// Another app came in front, or this one again.
    func aside(_ on: Bool) {
        guard on != isAside else { return }
        if on { read(counts: false) }
        isAside = on
        since = .now
    }
    @ObservationIgnored private var isAside = false
    private func finish() {
        guard isAtEnd, book.state != .finished else { return }
        book.state = .finished
        book.finished = .now
        later()
    }

    // MARK: Keeping the place

    @ObservationIgnored private var saving: Task<Void, Never>?
    private func later() {
        saving?.cancel()
        saving = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { save() } }
    }
    private func save() {
        guard !isClosed, let p = try? form.part(place.part) else { return }
        if book.state == .new { book.state = .reading }
        do { try model.keeper.library.setReading(book.id, Mark(p, place.at, place.at, colour: nil), done: done, state: book.state, finished: book.finished) } catch { fail(error) }
    }
    private func fail(_ e: any Error) { let t = "This could not be kept: \(e.localizedDescription)"; if model.messages.last != t { model.messages.append(t) } }
    func close() {
        guard !isClosed else { return }
        flushNote()
        stopAloud()
        read()
        save()
        saving?.cancel()
        isClosed = true
        over?.set()
        model.keeper.closeBook()
    }

    // MARK: Choosing words

    func choose(_ part: Int, _ a: Int, _ b: Int) {
        chosen = a == b ? nil : (part, min(a, b), max(a, b))
        strokes += 1
    }
    func unchoose() { if chosen != nil || card != nil { chosen = nil; card = nil; strokes += 1 } }
    var chosenText: String { chosen.flatMap { c in (try? form.part(c.part))?.words(c.a, c.b) } ?? "" }
    func copy(to board: NSPasteboard = .general) {
        guard mayCopy, chosen != nil else { return }
        board.clearContents()
        board.setString(chosenText.replacingOccurrences(of: "\u{FFFC}", with: ""), forType: .string)
    }
    func lookUp() {
        guard let c = card else { return }
        let w = chosenText.flat
        guard !w.isEmpty else { return }
        // The dictionaries on this Mac, asked without the network
        let t = DCSCopyTextDefinition(nil, w as CFString, CFRange(location: 0, length: (w as NSString).length))?.takeRetainedValue() as String?
        card = .word(w, t ?? "The dictionaries on this Mac have nothing for this.", box: c.box)
    }

    // MARK: Marks

    func marks(in part: Int) -> [Mark] { marks.filter { $0.isFound && $0.part == part } }
    /// The highlight at a letter; of several the shortest.
    func mark(at n: Int, in part: Int) -> Mark? { marks(in: part).filter { !$0.isBookmark && $0.start <= n && n < $0.end }.min { $0.end - $0.start < $1.end - $1.start } }
    private func kept() { model.refresh(); if let b = model.book(book.id) { book.marks = b.marks }; strokes += 1 }
    @discardableResult func highlight(_ c: Colour) -> Mark? {
        guard let s = chosen, let p = try? form.part(s.part) else { return nil }
        // Without empty space at its ends
        let t = p.words(s.a, s.b) as NSString, blank = CharacterSet.whitespacesAndNewlines
        var a = 0, b = t.length
        while a < b, UnicodeScalar(t.character(at: a)).map(blank.contains) == true { a += 1 }
        while b > a, UnicodeScalar(t.character(at: b - 1)).map(blank.contains) == true { b -= 1 }
        guard b > a else { return nil }
        if let same = marks(in: s.part).first(where: { !$0.isBookmark && $0.start == s.a + a && $0.end == s.a + b }) { chosen = nil; card = nil; return change(same) { $0.colour = c } }
        var m = Mark(p, s.a + a, s.a + b, colour: c)
        m.book = book.id
        m.chapter = chapterName(m.place)
        do { m = try model.keeper.library.add(m) } catch { fail(error); return nil }
        marks.append(m)
        sort()
        chosen = nil
        card = nil
        kept()
        return m
    }
    private func sort() { marks.sort { ($0.part, $0.start, $0.id) < ($1.part, $1.start, $1.id) } }
    @discardableResult private func change(_ m: Mark, _ body: (inout Mark) -> Void) -> Mark? {
        guard let k = marks.firstIndex(where: { $0.id == m.id }) else { return nil }
        var n = marks[k]
        body(&n)
        do { try model.keeper.library.update(n) } catch { fail(error); return nil }
        marks[k] = n
        if case .mark(let o, let box) = card, o.id == n.id { card = .mark(n, box: box) }
        kept()
        return n
    }
    func recolour(_ m: Mark, _ c: Colour) { change(m) { $0.colour = c } }
    func remove(_ m: Mark) {
        if note?.id == m.id, !flushNote() { return }
        guard let last = marks.first(where: { $0.id == m.id }) else { return }
        do { try model.keeper.library.remove(mark: m.id) } catch { fail(error); return }
        marks.removeAll { $0.id == m.id }
        card = nil
        kept()
        guard !last.isBookmark else { return }
        model.undo = .init(text: last.note.isEmpty ? "The highlight was removed." : "The highlight and its note were removed.") { [weak self, model] in
            guard let b = try? model.keeper.library.putBack(last) else { model.messages.append("The highlight could not be brought back."); return }
            if let self, self.book.id == b.book, !self.isClosed { var c = b; c.isFound = last.isFound; self.marks.append(c); self.sort(); self.strokes += 1 }
            model.refresh()
        }
    }
    /// Bookmarks on what can be seen now.
    var here: [Mark] {
        marks.filter { m in m.isBookmark && m.isFound && (isFixed ? leaves.contains { $0.part == m.part } : m.part == place.part && m.start >= place.at && (m.start < seenEnd.at || (m.start == place.at))) }
    }
    func toggleBookmark() {
        let some = here
        if !some.isEmpty { some.forEach(remove); return }
        guard let p = try? form.part(place.part) else { return }
        var m = Mark(p, place.at, place.at, colour: nil)
        m.book = book.id
        m.chapter = chapterName(place)
        do { m = try model.keeper.library.add(m) } catch { fail(error); return }
        marks.append(m)
        sort()
        kept()
    }

    /// The note that is being written. Kept at every pause, and when it is left.
    private(set) var note: (id: Int64, text: String)?
    @ObservationIgnored private var noting: Task<Void, Never>?
    func write(noteOf m: Mark) { guard flushNote() else { return }; note = (m.id, marks.first { $0.id == m.id }?.note ?? "") }
    func type(_ t: String) {
        guard let n = note, n.text != t else { return }
        note = (n.id, t)
        noting?.cancel()
        noting = Task {
            try? await Task.sleep(for: .milliseconds(700))
            // Until it is written, or left
            while !Task.isCancelled, !keepNote() { try? await Task.sleep(for: .seconds(3)) }
        }
    }
    private func keepNote() -> Bool {
        guard let n = note, let m = marks.first(where: { $0.id == n.id }), m.note != n.text else { return true }
        return change(m) { $0.note = n.text } != nil
    }
    /// False, and the note stays as it was typed, when it could not be written.
    @discardableResult func flushNote() -> Bool {
        guard keepNote() else { return false }
        dropNote()
        return true
    }
    func dropNote() { noting?.cancel(); noting = nil; note = nil }

    // MARK: Links and pictures

    func follow(_ l: Link, box: CGRect) {
        if let w = l.web { card = .web(w, box: box); return }
        guard let p = l.to else { return }
        if l.isNote == true, let t = try? form.part(p.part) {
            let words = t.words(p.at, l.end ?? p.at + 600).split(whereSeparator: \.isNewline).map { String($0).flat }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            if !words.isEmpty { card = .note(words, to: p, box: box); return }
        }
        jump(to: p)
    }
    /// An address as it is shown: signs that could hide or turn something are written as numbers.
    static func shown(_ s: String) -> String { s.unicodeScalars.map { $0.isASCII && $0.value > 32 && $0.value != 127 ? String($0) : String($0).utf8.map { String(format: "%%%02X", $0) }.joined() }.joined() }
    func openWeb(_ s: String) { card = nil; if let u = URL(string: s), ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") { model.hand(u, false) } }
    @ObservationIgnored private let painter = DispatchQueue(label: "novrin.books.pictures", qos: .userInitiated)
    @ObservationIgnored private var pictures: [String: CGImage] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var waiting: Set<String> = []
    private(set) var missing: Set<String> = []
    /// The picture if it is there; otherwise it is fetched, and the paper drawn again.
    func picture(_ name: String, side: Int = 1_600) -> CGImage? {
        let key = "\(side) \(name)"
        if let i = pictures[key] { return i }
        guard !waiting.contains(key), !missing.contains(key), !isClosed else { return nil }
        waiting.insert(key)
        let k = model.keeper, b = book
        away(painter, { try k.picture(b, name, side: side) }) { [weak self] r in
            guard let self else { return }
            waiting.remove(key)
            if case .success(let d) = r {
                pictures[key] = d.image
                order.append(key)
                if order.count > 30 { pictures[order.removeFirst()] = nil }
            } else { missing.insert(key) }
            strokes += 1
        }
        return nil
    }
    func enlarge(_ p: Picture?) { large = p.map { ($0.name, $0.alt) }; if p != nil { card = nil } }

    @ObservationIgnored private(set) var sheets: [Int: Drawing] = [:]
    @ObservationIgnored private var wide: [Int: Int] = [:]
    @ObservationIgnored private var fetching: Set<Int> = []
    private(set) var badSheets: Set<Int> = []
    /// Width and height of a sheet; until it was seen, that of its neighbour.
    private func shape(_ n: Int) -> CGSize { (sheets[n] ?? sheets.min { abs($0.key - n) < abs($1.key - n) }?.value).map { CGSize(width: $0.image.width, height: $0.image.height) } ?? CGSize(width: 1, height: 1.414) }
    func sheet(_ n: Int, width: Int) -> Drawing? {
        // In steps, so that a window that is being pulled does not ask for each width
        let w = min(5_000, (width + 199) / 200 * 200)
        if (wide[n] ?? 0) < w, !fetching.contains(n), !badSheets.contains(n), !isClosed { fetch(n, w) }
        return sheets[n]
    }
    private func fetch(_ n: Int, _ w: Int) {
        fetching.insert(n)
        let k = model.keeper, b = book, length = form.head.parts[n].length
        away(painter, { let d = try k.page(b, n, width: w); guard d.boxes.count == length else { throw CancellationError() }; return d }) { [weak self] r in
            guard let self else { return }
            fetching.remove(n)
            guard case .success(let d) = r else { badSheets.insert(n); strokes += 1; return }
            let was = shape(n)
            sheets[n] = d
            wide[n] = w
            if sheets.count > 8, let far = sheets.keys.max(by: { abs($0 - self.place.part) < abs($1 - self.place.part) }) { sheets[far] = nil; wide[far] = nil }
            if abs(was.width / was.height - d.image.shape) > 0.002, leaves.contains(where: { $0.part == n }) { arrange() }
            strokes += 1
            // The next one before it is wanted
            if let l = leaves.map(\.part).max(), n <= l, let m = part(after: l, 1), sheets[m] == nil, !fetching.contains(m), !badSheets.contains(m) { fetch(m, w) }
        }
    }

    // MARK: Searching in the book

    var question = "" { didSet { if question != oldValue { ask() } } }
    private(set) var hits: [Hit] = []
    private(set) var isFinding = false
    @ObservationIgnored private var over: Over?
    private func ask() {
        over?.set()
        let o = Over(), q = question, f = form
        over = o
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else { hits = []; isFinding = false; return }
        isFinding = true
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !o.isSet else { return }
            let r = (try? await apart { Search.inside(f, q, isOver: { o.isSet }) }) ?? []
            guard !o.isSet else { return }
            hits = r
            isFinding = false
        }
    }

    // MARK: Reading aloud

    private(set) var isAloud = false
    @ObservationIgnored private var sentences: (part: Int, all: [NSRange])?
    private func sentences(_ n: Int) -> [NSRange] {
        if let s = sentences, s.part == n { return s.all }
        guard let t = (try? form.part(n))?.text else { return [] }
        var out: [NSRange] = []
        t.enumerateSubstrings(in: NSRange(location: 0, length: t.length), options: [.bySentences, .substringNotRequired]) { _, r, _, _ in
            if !t.substring(with: r).flat.isEmpty { out.append(r) }
        }
        sentences = (n, out)
        return out
    }
    func toggleAloud() { if isAloud { stopAloud() } else { isAloud = true; if let c = chosen { chosen = nil; card = nil; speak(c.part, c.a) } else { speakFromHere() } } }
    private func speakFromHere() { speak(place.part, place.at) }
    private func speak(_ part: Int, _ at: Int) {
        var n = part, from = at
        while true {
            let all = sentences(n)
            if let k = all.first(where: { $0.location + $0.length > from }) { say(n, k); return }
            guard let m = self.part(after: n, 1) else { stopAloud(); return }
            n = m; from = 0
        }
    }
    private func say(_ n: Int, _ r: NSRange) {
        guard isAloud, let p = try? form.part(n) else { return }
        model.speaker.stop()
        spoken = (n, r.location, r.location + r.length)
        // The page follows the voice
        let at = Place(n, r.location)
        if isFixed ? !leaves.contains(where: { $0.part == n }) : (at < place || at >= seenEnd) { let s = spoken; read(); go(to: at); spoken = s }
        strokes += 1
        let h = model.habits
        model.speaker.say(p.words(r.location, r.location + r.length).flat, voice: h.voice, language: form.head.language ?? "", speed: h.speed) { [weak self] in
            guard let self, isAloud else { return }
            if isAtEnd, isPaged || isFixed { finish() }
            speak(n, r.location + r.length)
        }
    }
    func stopAloud() { guard isAloud else { return }; isAloud = false; spoken = nil; model.speaker.stop(); strokes += 1 }
}
extension CGImage { var shape: Double { Double(width) / Double(height) } }
