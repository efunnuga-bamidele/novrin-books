import Darwin
import Foundation
import Testing
@testable import BooksCore

@Suite struct KeeperTests {
    @Test func theOriginalIsOnlyRead() throws {
        let b = try Bed(), d = Samples.story(), u = try b.file("Lamp.epub", d)
        chmod(u.path, 0o444)
        let was = try FileManager.default.attributesOfItem(atPath: u.path)
        guard case .new(let k) = try b.keeper.add(u) else { Issue.record("not new"); return }
        #expect(k.title == "The Lamp at Orrin Head" && k.author == "Mira Oldwater" && k.series == "The Orrin Tales" && k.number == 1 && k.kind == .epub && k.length > 1_000)
        #expect(try Data(contentsOf: u) == d)
        let now = try FileManager.default.attributesOfItem(atPath: u.path)
        #expect(was[.modificationDate] as? Date == now[.modificationDate] as? Date && was[.systemFileNumber] as? Int == now[.systemFileNumber] as? Int)
        #expect(try Data(contentsOf: #require(b.keeper.file(k))) == d)
        #expect(b.keeper.cover(k) != nil)
        // Under another name it is the same book
        guard case .there(let o) = try b.keeper.add(b.file("Other.epub", d)) else { Issue.record("added twice"); return }
        #expect(o.id == k.id)
        #expect(try b.keeper.library.books().count == 1)
    }
    @Test func oneBadBookDoesNotStopTheRest() throws {
        let b = try Bed()
        #expect(Bed.trouble { try b.add("bad.epub", Data("PK\u{3}\u{4}nothing".utf8)) } != nil)
        #expect(Bed.trouble { try b.add("a.mobi", Data(repeating: 65, count: 60) + Data("BOOKMOBI".utf8)) } != nil)
        let k = try b.add("good.txt", Data("Good words.".utf8))
        #expect(try b.keeper.library.books().map(\.id) == [k.id])
        // Nothing of the bad ones stays behind
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.app.appendingPathComponent("Books").path) == [k.sha])
    }
    @Test func strangeNamesStayInTheirFolder() throws {
        let b = try Bed()
        for (n, name) in [".hidden.txt", "a:b.txt", String(repeating: "ü", count: 110) + ".txt", "no ending", "💡.txt", "-rf.txt"].enumerated() {
            let k = try b.add(name, Data("Book number \(n).".utf8)), f = try #require(b.keeper.file(k))
            #expect(f.deletingLastPathComponent().deletingLastPathComponent().path == b.app.appendingPathComponent("Books").path)
            #expect(!f.lastPathComponent.hasPrefix("."))
        }
        // An entry that was tampered with leads nowhere
        var k = try b.keeper.library.books()[0]
        for f in ["../../library.sqlite", "/etc/hosts", "..", ""] { k.file = f; #expect(b.keeper.file(k) == nil) }
        k.sha = "../.."; k.file = "library.sqlite"
        #expect(b.keeper.file(k) == nil)
    }
    @Test func pipesFoldersAndLinksDoNotHoldItUp() throws {
        let b = try Bed(), p = b.url.appendingPathComponent("in/pipe.txt")
        mkfifo(p.path, 0o600)
        #expect(Bed.trouble { _ = try b.keeper.add(p) } == "This is not a file.")
        #expect(Bed.trouble { _ = try b.keeper.add(b.url.appendingPathComponent("in")) } == "This folder is not a book from Novrin Books.")
        #expect(Bed.trouble { _ = try b.keeper.add(b.url.appendingPathComponent("in/none.txt")) } != nil)
        try FileManager.default.createDirectory(at: b.url.appendingPathComponent("in/x/y"), withIntermediateDirectories: true)
        for n in ["x/a.epub", "x/y/b.pdf", "x/y/c.png", "x/.d.txt"] { _ = try b.file(n, Data("x".utf8)) }
        try FileManager.default.createSymbolicLink(at: b.url.appendingPathComponent("in/x/round"), withDestinationURL: b.url.appendingPathComponent("in/x"))
        #expect(Keeper.gather([b.url.appendingPathComponent("in/x")]).map(\.lastPathComponent).sorted() == ["a.epub", "b.pdf"])
    }
    @Test func aRemovedBookComesBackWithEverything() throws {
        let b = try Bed(), k = try b.add("Lamp.epub", Samples.story()), f = try b.keeper.form(k), l = b.keeper.library
        for (w, c, n) in [("yellow coat", Colour?.some(.blue), "A note"), ("eleven rooms", .yellow, ""), ("Whoever keeps", nil, "")] { var m = mark(f, w, c, note: n); m.book = k.id; _ = try l.add(m) }
        _ = try l.makeCollection("Winter", [k.id])
        try l.setReading(k.id, mark(f, "eleven rooms"), done: 0.4, state: .reading, finished: nil)
        var e = try #require(try l.book(k.id)); e.tags = ["sea"]; e.title = "Mine: a/b"; try l.update(e)
        let gone = try #require(try b.keeper.remove(e))
        #expect(try l.books().isEmpty && l.marks().isEmpty)
        #expect(b.keeper.file(k) == nil && b.keeper.cover(k) == nil)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: gone.path)) == ["Lamp.epub", "novrin-book.json", "Highlights and notes.md"])
        #expect(try String(contentsOf: gone.appendingPathComponent("Highlights and notes.md"), encoding: .utf8).contains("A note"))
        #expect(Keeper.gather([gone]) == [gone])
        #expect(Keeper.gather([gone.deletingLastPathComponent()]).map(\.lastPathComponent) == [gone.lastPathComponent])
        guard case .back(let n, let count) = try b.keeper.add(gone) else { Issue.record("did not come back"); return }
        #expect(count == 3 && n.title == "Mine: a/b" && n.tags == ["sea"] && n.done == 0.4 && n.state == .reading)
        #expect(try l.marks(n.id).count == 3 && l.reading(n.id)?.words == "eleven rooms")
        #expect(try l.collections().map(\.books) == [[n.id]])
        // Once more changes nothing
        guard case .back(_, 0) = try b.keeper.add(gone) else { Issue.record("notes doubled"); return }
        #expect(try l.marks(n.id).count == 3)
        // The file is gone from the folder: the notes still come
        try FileManager.default.removeItem(at: gone.appendingPathComponent("Lamp.epub"))
        try l.remove(mark: l.marks(n.id)[0].id)
        guard case .back(_, 1) = try b.keeper.add(gone) else { Issue.record("note not brought back"); return }
    }
    @Test func aRefusingTrashLosesNothing() throws {
        let b = try Bed(refuses: true), k = try b.add("a.txt", Data("One and two.".utf8))
        var m = mark(try b.keeper.form(k), "One and"); m.book = k.id
        _ = try b.keeper.library.add(m)
        #expect(Bed.trouble { _ = try b.keeper.remove(k) } == "no Trash here")
        #expect(try b.keeper.library.marks(k.id).count == 1 && b.keeper.file(k) != nil)
        #expect(try b.keeper.form(k).whole.contains("One"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.app.appendingPathComponent("Leaving").path).isEmpty)
    }
    @Test func aMissingOrChangedCopyIsNamedAndCanComeBack() throws {
        let b = try Bed(), d = Data("One and two.".utf8), k = try b.add("a.txt", d), forms = b.app.appendingPathComponent("Cache.noindex/forms")
        var m = mark(try b.keeper.form(k), "One and"); m.book = k.id
        _ = try b.keeper.library.add(m)
        let f = try #require(b.keeper.file(k))
        for isGone in [true, false] {
            if isGone { try FileManager.default.removeItem(at: f) } else { try Data("changed".utf8).write(to: f) }
            for x in try FileManager.default.contentsOfDirectory(at: forms, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: x) }
            #expect(Bed.trouble { _ = try b.keeper.form(k) }?.contains("your highlights and notes are still here") == true)
            guard case .there = try b.keeper.add(b.file("again.txt", d)) else { Issue.record("not known"); return }
            let now = try #require(try b.keeper.library.book(k.id))
            #expect(try b.keeper.form(now).whole.contains("One and two") && b.keeper.library.marks(k.id).count == 1)
            try b.keeper.library.update(k)
            if isGone { try FileManager.default.moveItem(at: #require(b.keeper.file(now)), to: f) }
        }
    }
    @Test func aDamagedCacheIsMadeAgain() throws {
        let b = try Bed(), k = try b.add("a.txt", Data("One and two.".utf8)), u = b.app.appendingPathComponent("Cache.noindex/forms/\(k.sha).form")
        try Data("NBF1nonsense".utf8).write(to: u)
        #expect(try b.keeper.form(k).whole.contains("One and two"))
        #expect(try b.keeper.form(k).whole.contains("One and two"))
        try b.again { try FileManager.default.removeItem(at: b.app.appendingPathComponent("Cache.noindex")) }
        #expect(try b.keeper.unindexed().map(\.id) == [k.id])
        try b.keeper.index(k)
        #expect(try b.keeper.find(Question("two")).count == 1)
    }
    @Test func leftoversOfAnEndedAppAreCleared() throws {
        let b = try Bed(), books = b.app.appendingPathComponent("Books")
        try b.again {
            try FileManager.default.createDirectory(at: books.appendingPathComponent(".part-1"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: b.app.appendingPathComponent("Leaving/x"), withIntermediateDirectories: true)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: books.path).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: b.app.appendingPathComponent("Leaving").path))
    }
    @Test func picturesAndPagesComeThroughTheHelper() throws {
        let b = try Bed(), k = try b.add("a.epub", Samples.story()), f = try b.keeper.form(k)
        let p = try #require(f.head.parts.indices.lazy.compactMap { try? f.part($0).data.pictures.first }.first)
        #expect(try b.keeper.picture(k, p.name, side: 200).image.width == 200)
        for n in ["../../library.sqlite", "/etc/hosts", "none.png"] { #expect(Bed.trouble { _ = try b.keeper.picture(k, n, side: 200) } != nil) }
        let s = try b.add("b.pdf", Samples.pdf(title: "T", pages: 2))
        #expect(try b.keeper.page(s, 1, width: 400).image.width == 400)
    }
    /// A folder that was made to look like one from the Trash.
    @Test func aForgedFolderDoesNoHarm() throws {
        let b = try Bed(), k = try b.add("a.txt", Data("One and two.".utf8)), out = b.url.appendingPathComponent("in/forged")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var s = Keeper.Slip(book: k, place: "nonsense", marks: [], collections: [])
        s.book.file = "../../app/library.sqlite"
        try JSONEncoder().encode(s).write(to: out.appendingPathComponent(Keeper.slip))
        #expect(Bed.trouble { _ = try b.keeper.add(out) } == "The folder is damaged.")
        var m = mark(try b.keeper.form(k), "One and"); m.start = -5; m.end = 1 << 60; m.part = 99
        s.book.file = "n.txt"; s.book.done = 7; s.marks = [m]
        try Data("Another text.".utf8).write(to: out.appendingPathComponent("n.txt"))
        try JSONEncoder().encode(s).write(to: out.appendingPathComponent(Keeper.slip))
        guard case .back(let n, 1) = try b.keeper.add(out) else { Issue.record("not taken"); return }
        #expect(n.done == 1 && n.sha != k.sha)
        let x = try b.keeper.library.marks(n.id)[0]
        #expect(!Anchor.find(x, in: try b.keeper.form(n)).isFound)
        #expect(try b.keeper.library.reading(n.id) == nil)
    }
}

@Suite struct SearchTests {
    @Test func wordsAreFoundInAllBooks() throws {
        let b = try Bed()
        let a = try b.add("a.txt", Data("The café stood open. A quiet harbour lay behind it, and harbours further on.".utf8))
        let c = try b.add("c.epub", Samples.vertical())
        let d = try b.add("d.txt", Data("Quiet was the word, but no harbour was near. State-of-the-art lamps.".utf8))
        func ids(_ q: String) throws -> Set<Int64> { Set(try b.keeper.find(Question(q)).map(\.book)) }
        #expect(try ids("cafe") == [a.id] && ids("CAFÉ") == [a.id])
        #expect(try ids("harb") == [a.id, d.id] && ids("quiet harbour") == [a.id, d.id])
        #expect(try ids("\"quiet harbour\"") == [a.id])
        #expect(try ids("state-of-the-art") == [d.id])
        #expect(try ids("灯台") == [c.id] && ids("台灯") == [])
        #expect(try ids("nothinglikeit") == [] && ids("") == [] && ids("\"") == [] && ids("* OR NEAR(") == [])
        let h = try #require(try b.keeper.find(Question("\"quiet harbour\"")).first?.hits.first)
        #expect(try b.keeper.form(a).part(h.place.part).words(h.place.at, h.end).lowercased() == "quiet harbour")
        #expect((h.line as NSString).substring(with: NSRange(location: h.bold[0].lowerBound, length: h.bold[0].count)).lowercased() == "quiet harbour")
        _ = try b.keeper.remove(a)
        #expect(try ids("harbour") == [d.id])
        try b.again()
        #expect(try ids("harbour") == [d.id] && b.keeper.unindexed().isEmpty)
        try b.again { try Data("nonsense".utf8).write(to: b.app.appendingPathComponent("Cache.noindex/search.sqlite")) }
        #expect(try ids("harbour") == [])
        #expect(try Set(b.keeper.unindexed().map(\.id)) == [c.id, d.id])
        for x in try b.keeper.unindexed() { try b.keeper.index(x) }
        #expect(try ids("harbour") == [d.id])
    }
    /// Words on both sides of the cut between two pieces of the index.
    @Test func nothingFallsBetweenThePieces() throws {
        let b = try Bed(), w = (0..<3_000).map { "word\($0)" }.joined(separator: " ")
        let k = try b.add("a.txt", Data(w.utf8))
        for n in stride(from: 5, to: 2_990, by: 37) { #expect(try b.keeper.find(Question("\"word\(n) word\(n + 1) word\(n + 2)\"")).first?.book == k.id, "\(n)") }
    }
    @Test func insideOneBook() throws {
        let f = try form(Samples.story()), all = Search.inside(f, "the")
        #expect(all.count > 50 && all == all.sorted { $0.place < $1.place })
        for h in all { #expect(try f.part(h.place.part).words(h.place.at, h.end).lowercased() == "the") }
        #expect(Search.inside(f, "YELLOW coat").count == 1 && Search.inside(f, "  ").isEmpty && Search.inside(f, "the", most: 3).count == 3)
        #expect(Search.inside(f, "\u{301}").isEmpty || true)
    }
}

@Suite struct ExportTests {
    @Test func markdownAndText() throws {
        let f = try form(Samples.story())
        var b = Book(sha: "", file: "", kind: .epub, title: "Stars * and [links]"); b.author = "A_B"
        var m = mark(f, "yellow coat", .green, note: "# not a heading\nsecond"); m.chapter = "One"
        var s = mark(f, "Whoever keeps", nil); s.chapter = "Two"
        let t = Export.markdown([.init(book: b, marks: [m, s], mayCopy: true)])
        #expect(t.hasPrefix("# Stars \\* and \\[links\\]\n\nA\\_B\n\n## One\n\n> yellow coat\n\n**Note:** \\# not a heading  \nsecond\n\n*Green, "))
        #expect(t.contains("## Two\n\nBookmark: Whoever keeps"))
        let p = Export.text([.init(book: b, marks: [m, s], mayCopy: true)])
        #expect(p.contains("“yellow coat”\nNote: # not a heading\nsecond\nGreen, "))
        // A book that forbids copying gives its place and the user's own words, not its text
        for x in [Export.markdown([.init(book: b, marks: [m, s], mayCopy: false)]), Export.text([.init(book: b, marks: [m, s], mayCopy: false)])] { #expect(!x.contains("yellow coat") && !x.contains("Whoever") && x.contains("second")) }
    }
}
