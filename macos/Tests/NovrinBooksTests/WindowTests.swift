import AppKit
import Testing
@testable import BooksCore
@testable import NovrinBooks

/// A shelf of its own in a temporary folder, with a paper to click on. Silent, and it opens nothing.
@MainActor final class Desk {
    let url: URL, keeper: Keeper, m: BooksModel, voice = Demo.Silent()
    var opened: [URL] = []
    let scroll = LeafScroll(frame: NSRect(x: 0, y: 0, width: 1_000, height: 700)), leaf = LeafView(frame: .zero)
    init() async throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("books-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("in"), withIntermediateDirectories: true)
        let program = Bundle(for: Desk.self).bundleURL.deletingLastPathComponent().appendingPathComponent("NovrinBooks")
        let k = Keeper(place: url.appendingPathComponent("app"), program: program, trash: Demo.Bin(folder: url.appendingPathComponent("bin")))
        #expect(try k.claim())
        keeper = k
        m = BooksModel(keeper: k)
        m.speaker = voice
        m.hand = { [weak self] u, _ in self?.opened.append(u) }
        scroll.documentView = leaf
        scroll.verticalScrollElasticity = .none
        m.start()
        try await wait { self.m.isOpen }
    }
    deinit { keeper.stop(); try? FileManager.default.removeItem(at: url) }
    func wait(_ what: String = "", _ check: () -> Bool) async throws {
        // Long, because the Mac may be busy
        for _ in 0..<3_000 { if check() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("waited in vain \(what); messages: \(m.messages) refused: \(m.refused.map(\.reason))")
    }
    func add(_ name: String, _ d: Data) async throws -> Book {
        let u = url.appendingPathComponent("in/" + name), n = m.books.count
        try d.write(to: u)
        m.add([u])
        try await wait("for the book") { self.m.books.count > n && self.m.adding == nil }
        return m.books.max { $0.id < $1.id }!
    }
    func open(_ b: Book, _ change: (inout Look) -> Void = { _ in }) async throws -> ReaderModel {
        look(change)
        m.open(b.id)
        try await wait("for the reader") { self.m.reader?.book.id == b.id }
        let r = m.reader!
        r.resize(CGSize(width: 1_000, height: 700))
        leaf.reader = r; scroll.reader = r
        leaf.update()
        return r
    }
    func look(_ change: (inout Look) -> Void) { var l = m.look; change(&l); m.set(look: l); if leaf.reader != nil { leaf.update() } }
    /// Drags over words as the mouse does.
    func drag(_ r: ReaderModel, _ words: String) throws {
        let h = try #require(Search.inside(r.form, words, most: 1).first)
        r.jump(to: h.place); leaf.update()
        let b = leaf.boxes(h.place.part, h.place.at, h.end), a = try #require(b.first), z = try #require(b.last)
        if r.isVertical { leaf.down(CGPoint(x: a.midX, y: a.minY + 1), clicks: 1); leaf.drag(CGPoint(x: z.midX, y: z.maxY - 1)); leaf.up(CGPoint(x: z.midX, y: z.maxY - 1), clicks: 1) } else {
            leaf.down(CGPoint(x: r.form.block(h) ? a.maxX - 1 : a.minX + 1, y: a.midY), clicks: 1); let e = CGPoint(x: r.form.block(h) ? z.minX + 1 : z.maxX - 1, y: z.midY); leaf.drag(e); leaf.up(e, clicks: 1)
        }
    }
    func click(_ q: CGPoint, _ n: Int = 1) { leaf.down(q, clicks: n); leaf.up(q, clicks: n); leaf.update() }
}
private extension Form { func block(_ h: Hit) -> Bool { (try? part(h.place.part))?.data.blocks.first { $0.a <= h.place.at && h.place.at < $0.b }?.isRTL == true } }
private func bookmark(_ m: Mark) -> String { "\(m.part) \(m.start) \(m.end) \(m.words)" }

@MainActor @Suite struct WindowTests {
    @Test func everyLetterIsOnExactlyOnePage() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story())
        for k in 0..<4 {
            let r = try await d.open(b) { $0.columns = k % 2 == 0 ? .one : .two; $0.size = k < 2 ? 18 : 31 }
            r.jump(to: r.form.start)
            var last = r.form.start, pages = 1
            #expect(!r.hasBefore)
            while r.hasNext {
                let end = r.seenEnd
                r.next()
                #expect(r.form.position(r.place) == r.form.position(end) || r.place.at == 0, "a gap")
                #expect(r.place > last)
                last = r.place; pages += 1
            }
            #expect(r.isAtEnd && r.done == 1)
            while r.hasBefore { r.previous(); pages -= 1 }
            #expect(pages == 1 && r.place == r.form.start)
            d.m.closeReader()
        }
    }
    @Test func thePlaceStaysThroughEveryChangeOfTheLook() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story()), r = try await d.open(b)
        for w in ["Whoever keeps a light", "three strokes", "yellow coat"] {
            let p = try #require(Search.inside(r.form, w, most: 1).first).place
            r.jump(to: p)
            for n in 0..<24 {
                d.look { $0.size = [12, 40, 18, 27][n % 4]; $0.scrolls = n % 3 == 1; $0.columns = [.one, .two, .auto][n / 2 % 3]; $0.face = Look.Face.allCases[n % 8]; $0.spacing = 1 + Double(n % 5) * 0.3; $0.justifies = n % 2 == 0 }
                r.resize(CGSize(width: 500 + 90 * (n % 9), height: 400 + 50 * (n % 7))); d.leaf.update()
                #expect(r.place == p)
                #expect(r.place >= Place(p.part, 0) && r.seenEnd > p, "the place can be seen")
            }
        }
        // And after closing and opening the book
        let p = r.place
        d.m.closeReader()
        let s = try await d.open(b)
        #expect(s.place == p && s.back.isEmpty)
    }
    @Test func highlightsStayOnTheirWords() async throws {
        let d = try await Desk()
        for (name, data, words) in [("a.epub", Samples.story(), ["began again without any sign", "three strokes, sometimes four", "If the bell rings"]), ("v.epub", Samples.vertical(), ["古い時計を直し", "と彼は言った。"]), ("h.epub", Samples.hebrew(), ["הנמל בשעה שש"]), ("p.pdf", Samples.pdf(title: "Tides", pages: 3), ["Page 2 of Tides"])] {
            let b = try await d.add(name, data), r = try await d.open(b)
            for w in words {
                if r.isFixed { r.jump(to: Place(1, 0)); d.leaf.update(); d.leaf.display(); _ = r.sheet(1, width: 800); try await d.wait("for the sheet") { r.sheets[1] != nil }; d.leaf.update() }
                try d.drag(r, w)
                #expect(r.chosenText.flat == w, "\(name)")
                guard case .chosen? = r.card else { Issue.record("no card"); return }
                let m = try #require(r.highlight(.green))
                #expect(m.words.flat == w)
            }
            let before = r.marks.map(bookmark)
            for n in 0..<6 {
                d.look { $0.size = [14, 33, 20][n % 3]; $0.scrolls = n % 2 == 1 }
                for m in r.marks {
                    r.jump(to: m.place); d.leaf.update()
                    if r.isFixed { try await d.wait { r.sheets[m.part] != nil } }
                    let q = try #require(d.leaf.boxes(m.part, m.start, m.end).first)
                    // What lies under the colour is the first of its words
                    let l = try #require(r.leaves.first { $0.part == m.part }), n = d.leaf.letter(l, r.isVertical ? CGPoint(x: q.midX, y: q.minY + 2) : CGPoint(x: name == "h.epub" ? q.maxX - 2 : q.minX + 2, y: q.midY), isNear: false)
                    #expect(n == m.start, "\(name) \(m.words)")
                    #expect(r.mark(at: m.start, in: m.part)?.id == m.id)
                }
            }
            #expect(r.marks.map(bookmark) == before)
            #expect(try d.m.keeper.library.marks(b.id).map(bookmark) == before)
            d.m.closeReader()
        }
    }
    @Test func aNoteIsKeptEvenWhenTheBookClosesAtOnce() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story()), r = try await d.open(b)
        try d.drag(r, "yellow coat")
        let m = try #require(r.highlight(.blue))
        r.write(noteOf: m)
        r.type("Who is t"); r.type("Who is this?")
        d.m.closeReader()
        #expect(try d.m.keeper.library.marks(b.id).map(\.note) == ["Who is this?"])
        // Another note begins while one is written
        let s = try await d.open(b)
        try d.drag(s, "old spoons")
        let n = try #require(s.highlight(.pink))
        s.write(noteOf: s.marks.first { $0.id == m.id }!); s.type("Changed")
        s.write(noteOf: n)
        #expect(try d.m.keeper.library.marks(b.id).first { $0.id == m.id }?.note == "Changed")
        // Removed and taken back, with its note
        s.flushNote()
        s.remove(s.marks.first { $0.id == m.id }!)
        #expect(try d.m.keeper.library.marks(b.id).count == 1)
        d.m.undo?.go()
        #expect(try Set(d.m.keeper.library.marks(b.id).map(\.note)) == ["Changed", ""] && s.marks.count == 2)
        // Colour over the same words changes the one there is
        try d.drag(s, "old spoons")
        s.highlight(.green)
        #expect(s.marks.count == 2 && s.marks.contains { $0.colour == .green && $0.words == "old spoons" })
    }
    @Test func aNoteThatCannotBeWrittenIsNotThrownAway() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story()), r = try await d.open(b)
        try d.drag(r, "yellow coat")
        let m = try #require(r.highlight(.blue))
        try d.drag(r, "old spoons")
        let n = try #require(r.highlight(.pink))
        r.panel = .marks
        r.write(noteOf: m); r.type("A long thought.")
        // Nothing can be written any more
        d.keeper.library.close()
        var asked = 0
        d.m.asksAboutNote = { t in asked += 1; #expect(t == "A long thought."); return .stay }
        #expect(!r.flushNote() && r.note?.text == "A long thought.")
        r.write(noteOf: n); #expect(r.note?.id == m.id)
        r.panel = nil; #expect(r.note?.text == "A long thought.")
        #expect(!d.m.closeReader() && d.m.reader === r && asked == 1 && r.panel == .marks)
        // The disk is there again: the text goes in without another key
        try d.keeper.library.open()
        try await d.wait("for the note") { (try? d.keeper.library.marks(b.id).first { $0.id == m.id }?.note) == "A long thought." }
        r.type("Another."); d.keeper.library.close()
        let p = NSPasteboard(name: .init("novrin-books-test-\(UUID().uuidString)")); defer { p.releaseGlobally() }
        d.m.board = p
        d.m.asksAboutNote = { _ in .copy }
        #expect(d.m.closeReader() && d.m.reader == nil && p.string(forType: .string) == "Another.")
    }
    /// With the view that watches the scrolling, as in the window.
    @Test func aShorterPaperDoesNotMoveThePlace() async throws {
        let d = try await Desk(), b = try await d.add("a.txt", Samples.long(60_000, hasChapters: false)), r = try await d.open(b) { $0.scrolls = true; $0.size = 30 }
        let watch = LeafArea.Watch()
        watch.view = d.leaf
        d.scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(watch, selector: #selector(LeafArea.Watch.moved), name: NSView.boundsDidChangeNotification, object: d.scroll.contentView)
        defer { NotificationCenter.default.removeObserver(watch) }
        r.jump(to: Place(0, r.form.head.parts[0].length - 300)); d.leaf.update()
        let p = r.place
        for s in [12.0, 40, 16, 33, 18] { d.look { $0.size = s }; d.scroll.layoutSubtreeIfNeeded(); #expect(r.place == p, "\(s)") }
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: 900)); #expect(r.place != p, "the watch works")
    }
    @Test func aBookOnItsWayOutIsNotOpened() async throws {
        let d = try await Desk(), b = try await d.add("b.txt", Data("Some words.".utf8))
        d.m.remove([b.id])
        d.m.open(b.id)
        #expect(d.m.opening == nil)
        try await d.wait { d.m.books.isEmpty }
        #expect(d.m.reader == nil)
    }
    @Test func anAddressHidesNothing() {
        #expect(ReaderModel.shown("https://a.org/\u{202E}gpj.exe") == "https://a.org/%E2%80%AEgpj.exe" && ReaderModel.shown("https://a.org/x?y=1").hasSuffix("x?y=1"))
    }
    /// Exactly the words that were dragged over, far down a page and after signs that count double.
    @Test func aDragInAPDFTakesItsWords() async throws {
        var lines = (0..<33).map { "Line \($0) stands here with plain words" }
        lines[8] = "The 😀 stands after them"; lines[14] = "an office is fluffy"; lines[20] = "here is שלום in it"
        let d = try await Desk(), b = try await d.add("a.pdf", Samples.page(lines)), r = try await d.open(b)
        d.leaf.update(); _ = r.sheet(0, width: 800)
        try await d.wait("for the page") { r.sheets[0] != nil }
        for w in ["Line 3 stands", "after them", "office", "fluffy", "Line 32 stands here"] { try d.drag(r, w); #expect(r.highlight(.green)?.words == w) }
        // A sign that counts double is never cut in half, wherever the drag ends in it
        let t = try r.form.part(0).text, face = t.range(of: "😀")
        try #require(face.location != NSNotFound)
        let one = try #require(d.leaf.boxes(0, face.location, NSMaxRange(face)).first), next = try #require(d.leaf.boxes(0, NSMaxRange(face) + 4, NSMaxRange(face) + 5).first)
        for part in [0.1, 0.4, 0.6, 0.9] {
            d.leaf.down(CGPoint(x: one.minX + one.width * part, y: one.midY), clicks: 1); d.leaf.drag(CGPoint(x: next.midX, y: one.midY)); d.leaf.up(CGPoint(x: next.midX, y: one.midY), clicks: 1)
            let got = try #require(r.highlight(.green)?.words)
            #expect(got.hasPrefix("😀") == (part < 0.5) && !got.contains("\u{FFFD}") && got.utf16.count > 1, "\(part): \(got)")
        }
        // Hebrew runs to the left
        let h = try #require(Search.inside(r.form, "שלום", most: 1).first), q = try #require(d.leaf.boxes(0, h.place.at, h.end).first)
        d.leaf.down(CGPoint(x: q.maxX - 1, y: q.midY), clicks: 1); d.leaf.drag(CGPoint(x: q.minX + 1, y: q.midY)); d.leaf.up(CGPoint(x: q.minX + 1, y: q.midY), clicks: 1)
        #expect(r.highlight(.green)?.words == "שלום")
    }
    @Test func aBookmarkComesAndGoes() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story()), r = try await d.open(b)
        r.next(); r.next()
        r.toggleBookmark()
        #expect(r.here.count == 1)
        r.next(); #expect(r.here.isEmpty)
        r.previous(); #expect(r.here.count == 1)
        d.look { $0.size = 30 }; #expect(r.here.count == 1)
        r.toggleBookmark(); #expect(r.here.isEmpty)
        #expect(try d.m.keeper.library.marks(b.id).isEmpty)
    }
    @Test func linksAskAndComeBack() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story()), r = try await d.open(b)
        func press(_ w: String) throws { let h = try #require(Search.inside(r.form, w, most: 1).first); r.jump(to: h.place); d.leaf.update(); let q = try #require(d.leaf.boxes(h.place.part, h.place.at, h.end).first); d.click(CGPoint(x: q.midX, y: q.midY)) }
        try press("example.org/lamps")
        guard case .web("https://example.org/lamps", _)? = r.card else { Issue.record("not asked"); return }
        #expect(d.opened.isEmpty)
        r.openWeb("https://example.org/lamps")
        #expect(d.opened.map(\.absoluteString) == ["https://example.org/lamps"])
        for u in ["file:///etc/hosts", "javascript:alert(1)", "x-apple.systempreferences:x", "novrin:a", ""] { r.openWeb(u) }
        #expect(d.opened.count == 1)
        try press("On the ferry")
        #expect(r.place.part == 0)
        let n = r.back.count
        r.goBack()
        #expect(r.place.part == 1 && r.back.count == n - 1)
        // The note stands in place
        let l = try #require(try r.form.part(0).data.links.first { $0.isNote == true })
        r.follow(l, box: .zero)
        guard case .note(let t, _, _)? = r.card else { Issue.record("no note"); return }
        #expect(t.contains("four hundred and twelve") && r.place.part == 1)
    }
    @Test func readingAloudFollowsTheText() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.simple(4, title: "T", author: "A", chapters: 3, paragraphs: 3)), r = try await d.open(b) { $0.size = 34; $0.columns = .one }
        r.toggleAloud()
        var steps = 0
        while r.isAloud, steps < 500 {
            let s = try #require(r.spoken)
            #expect(Place(s.part, s.a) >= r.place && Place(s.part, s.a) < r.seenEnd, "the page follows")
            d.voice.finish(); steps += 1
        }
        #expect(!r.isAloud && r.isAtEnd && steps < 500)
        // Nothing left out, nothing said twice
        #expect(d.voice.said.joined(separator: " ").flat == r.form.head.parts.indices.map { try! r.form.part($0).data.text }.joined(separator: " ").flat)
        r.goBack(); r.toggleAloud(); d.m.closeReader()
        #expect(!r.isAloud)
    }
    @Test func scrollingKeepsThePlaceToo() async throws {
        let d = try await Desk(), b = try await d.add("a.txt", Samples.long(200_000)), r = try await d.open(b) { $0.scrolls = true }
        #expect(r.paper.height > 2_000)
        r.scrolled(to: 1_500, isBottom: false)
        let p = r.place
        #expect(p.at > 0)
        #expect(abs(r.stand - 1_500) < 60)
        d.look { $0.size = 30 }
        #expect(r.place == p && r.stand > 1_500)
        let q = d.leaf.boxes(p.part, p.at, p.at + 1).first
        #expect(abs((q?.minY ?? 0) - d.scroll.contentView.bounds.minY) < 2, "it stands at the top")
        d.look { $0.size = 18; $0.scrolls = false }
        #expect(r.place == p)
        r.next()
        #expect(r.place > p)
    }
    @Test func finishingAndTheShelf() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.simple(5, title: "The Small One", author: "Ada Zorn", chapters: 2, paragraphs: 3)), c = try await d.add("b.txt", Data("Beta. A quiet harbour.".utf8))
        let r = try await d.open(b)
        while r.hasNext { r.next() }
        d.m.closeReader()
        #expect(d.m.book(b.id)?.state == .finished && d.m.book(b.id)?.done == 1 && d.m.book(b.id)?.finished != nil)
        d.m.order = .title; #expect(d.m.shelf.map(\.id) == [c.id, b.id])
        d.m.order = .author; #expect(d.m.shelf.map(\.id) == [c.id, b.id])
        d.m.filter = .state(.finished); #expect(d.m.shelf.map(\.id) == [b.id])
        d.m.filter = .all; d.m.question = "zorn"; #expect(d.m.shelf.map(\.id) == [b.id])
        d.m.question = "quiet harbour"
        try await d.wait("for the search") { !d.m.isFinding && d.m.found.contains { $0.book == c.id } }
        #expect(d.m.shelf.isEmpty)
        d.m.question = ""
        d.m.remove([c.id])
        try await d.wait("for the Trash") { d.m.books.count == 1 && d.m.undo != nil }
        d.m.undo?.go()
        try await d.wait("for the way back") { d.m.books.count == 2 && d.m.adding == nil }
    }
    @Test func aBookThatForbidsCopyingIsNotCopied() async throws {
        let d = try await Desk(), b = try await d.add("a.pdf", Samples.pdf(title: "T", pages: 1, mayCopy: false)), r = try await d.open(b), p = NSPasteboard(name: .init("novrin-books-test-\(UUID().uuidString)"))
        defer { p.releaseGlobally() }
        p.clearContents(); p.setString("before", forType: .string)
        r.choose(0, 0, 6); r.copy(to: p)
        #expect(p.string(forType: .string) == "before")
        d.m.closeReader()
        let c = try await d.add("b.txt", Data("Some words.".utf8)), s = try await d.open(c)
        s.choose(0, 0, 4); s.copy(to: p)
        #expect(p.string(forType: .string) == "Some")
    }
    @Test func doubleAndTripleClicks() async throws {
        let d = try await Desk(), b = try await d.add("a.epub", Samples.story()), r = try await d.open(b), h = try #require(Search.inside(r.form, "regret", most: 1).first)
        let q = d.leaf.boxes(h.place.part, h.place.at, h.end)[0]
        d.click(CGPoint(x: q.midX, y: q.midY), 2); #expect(r.chosenText == "regret")
        d.click(CGPoint(x: q.midX, y: q.midY), 3); #expect(r.chosenText.hasPrefix("The water was") && r.chosenText.hasSuffix("regret."))
        let p = r.place
        d.click(CGPoint(x: 990, y: 300)); #expect(r.chosen == nil && r.place == p, "a click that closes something turns no page")
        d.click(CGPoint(x: 990, y: 300)); #expect(r.place > p)
        d.click(CGPoint(x: 8, y: 300)); #expect(r.place == p)
    }
}
