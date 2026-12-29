import Foundation
import SQLite3
import Testing
@testable import BooksCore

func mark(_ f: Form, _ words: String, _ c: Colour? = .yellow, note: String = "") -> Mark {
    let (p, r) = f.find(words)!
    var m = Mark(p, r.location, r.location + r.length, colour: c)
    m.note = note
    return m
}

@Suite struct LibraryTests {
    private func book(_ n: Int, _ title: String = "T") -> Book { Book(sha: String(format: "%064x", n), file: "a.txt", kind: .text, title: title) }

    @Test func whatTheUserMadeIsStillThere() throws {
        let b = try Bed()
        let k = try b.add("a.epub", Samples.story()), f = try b.keeper.form(k)
        var m = mark(f, "yellow coat", .green, note: "Who?\nA second line")
        m.book = k.id
        m = try b.keeper.library.add(m)
        var s = mark(f, "Whoever keeps a light", nil)
        s.book = k.id
        _ = try b.keeper.library.add(s)
        var e = k
        e.title = "Other"; e.tags = ["sea", "a, b"]; e.state = .finished; e.number = 2.5
        try b.keeper.library.update(e)
        let c = try b.keeper.library.makeCollection("Winter", [k.id])
        try b.keeper.library.setReading(k.id, mark(f, "The water was"), done: 0.25, state: .reading, finished: nil)
        var l = Look(); l.size = 22; l.paper = .sepia
        try b.keeper.library.set(look: l)
        try b.keeper.library.read(60, of: k.id); try b.keeper.library.read(30, of: k.id)
        try b.again()
        let g = try #require(try b.keeper.library.books().first)
        #expect(g.title == "Other" && g.tags == ["sea", "a, b"] && g.state == .reading && g.number == 2.5 && g.done == 0.25 && g.marks == 2)
        let all = try b.keeper.library.marks(k.id)
        #expect(all.first { !$0.isBookmark }?.note == "Who?\nA second line" && all.first { !$0.isBookmark }?.words == "yellow coat" && all.count == 2)
        #expect(all.first { $0.isBookmark }?.words.hasPrefix("Whoever keeps") == true)
        #expect(try b.keeper.library.collections() == [Collection(id: c, name: "Winter", books: [k.id])])
        #expect(try b.keeper.library.reading(k.id)?.words == "The water was")
        #expect(b.keeper.library.look.size == 22 && b.keeper.library.look.paper == .sepia)
        #expect(try b.keeper.library.days(since: "2000-01-01").map(\.seconds) == [90])
        // Only colour and note of a mark change
        m.note = "New"; m.colour = .pink; m.start = 0
        try b.keeper.library.update(m)
        let n = try #require(try b.keeper.library.marks(k.id).first { $0.id == m.id })
        #expect(n.note == "New" && n.colour == .pink && n.start != 0)
        try b.keeper.library.remove(mark: m.id)
        #expect(Bed.trouble { try b.keeper.library.update(m) } != nil)
    }
    @Test func copiesAreKeptForSevenDays() throws {
        let b = try Bed(), l = b.keeper.library
        for d in 1...9 { _ = try l.add(book(d)); try l.keepCopy(renews: false, day: "2030-01-0\(d)") }
        #expect(l.soundCopies().map { $0.dropFirst(8).prefix(10) } == (3...9).reversed().map { "2030-01-0\($0)" })
        func count(_ n: String) throws -> Int64 { let d = try Database(l.copies.appendingPathComponent(n), readOnly: true); defer { d.close() }; return try d.number("select count(*) from books") }
        #expect(try count("library 2030-01-05.sqlite") == 5)
        try l.keepCopy(renews: false, day: "2030-01-05"); #expect(try count("library 2030-01-05.sqlite") == 5)
        try l.keepCopy(renews: true, day: "2030-01-05"); #expect(try count("library 2030-01-05.sqlite") == 9)
    }
    @Test func aNewerLibraryIsLeftAlone() throws {
        let b = try Bed(), f = b.app.appendingPathComponent("library.sqlite")
        _ = try b.add("a.txt", Data("One.".utf8))
        b.keeper.stop()
        let d = try Database(f); try d.run("pragma user_version=2"); d.close()
        let was = try Data(contentsOf: f)
        #expect(throws: LibraryProblem.newer) { try b.keeper.library.open() }
        #expect(!b.keeper.library.isOpen)
        #expect(try Data(contentsOf: f) == was)
        let o = try Database(f); try o.run("pragma user_version=1"); o.close()
    }
    @Test func aDamagedLibraryIsPutAsideAndNeverWrittenOver() throws {
        let b = try Bed(), f = b.app.appendingPathComponent("library.sqlite")
        let k = try b.add("a.txt", Data("One and two.".utf8))
        var m = mark(try b.keeper.form(k), "One and two"); m.book = k.id
        _ = try b.keeper.library.add(m)
        b.keeper.stop()
        var d = try Data(contentsOf: f)
        for n in 0..<d.count where n >= 100 { d[n] = UInt8(truncatingIfNeeded: n &* 31) }
        for e in ["-wal", "-shm"] { try? FileManager.default.removeItem(at: b.app.appendingPathComponent("library.sqlite" + e)) }
        try d.write(to: f)
        var copies: [String] = []
        do { try b.keeper.library.open(); Issue.record("a damaged library was opened") } catch LibraryProblem.damaged(let c) { copies = c }
        #expect(copies.count == 1)
        #expect(try Data(contentsOf: f) == d)
        try b.keeper.replaceLibrary(with: copies[0])
        #expect(try b.keeper.library.marks().map(\.words) == ["One and two"])
        let aside = try #require(try FileManager.default.contentsOfDirectory(atPath: b.app.path).first { $0.hasPrefix("Set aside") })
        #expect(try Data(contentsOf: b.app.appendingPathComponent(aside + "/library.sqlite")) == d)
        #expect(try b.keeper.form(k).whole.contains("One and two"))
    }
    /// As it comes back from a backup.
    @Test func aLibraryWithoutItsSideFilesIsOpened() throws {
        let b = try Bed()
        _ = try b.add("a.txt", Data("One.".utf8))
        try b.again { for e in ["-wal", "-shm"] { try? FileManager.default.removeItem(at: b.app.appendingPathComponent("library.sqlite" + e)) } }
        #expect(try b.keeper.library.books().count == 1)
    }
    @Test func aLostLibraryIsNotBegunAnewSilently() throws {
        let b = try Bed(), f = b.app.appendingPathComponent("library.sqlite")
        let k = try b.add("a.txt", Data("One.".utf8))
        b.keeper.stop()
        for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: b.app.appendingPathComponent("library.sqlite" + e)) }
        for _ in 0..<2 { do { try b.keeper.library.open(); Issue.record("began an empty library") } catch LibraryProblem.damaged(let c) { #expect(c.count == 1) } }
        #expect(!FileManager.default.fileExists(atPath: f.path))
        // Beginning anew is the user's choice; books and copies stay
        try b.keeper.replaceLibrary(with: nil)
        #expect(try b.keeper.library.books().isEmpty)
        #expect(b.keeper.orphans().count == 1)
        #expect(try b.keeper.add(b.keeper.orphans()[0]).isNew)
        #expect(try b.keeper.library.books().map(\.sha) == [k.sha] && b.keeper.orphans().isEmpty)
        let aside = try #require(try FileManager.default.contentsOfDirectory(atPath: b.app.path).first { $0.hasPrefix("Set aside") })
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.app.appendingPathComponent(aside + "/Safety copies").path).count == 1)
    }
    @Test func aFirstLibraryThatWasInterruptedBeginsAgain() throws {
        let b = try Bed(), f = b.app.appendingPathComponent("library.sqlite")
        b.keeper.stop()
        for e in ["library.sqlite", "library.sqlite-wal", "library.sqlite-shm", "Safety copies"] { try? FileManager.default.removeItem(at: b.app.appendingPathComponent(e)) }
        try Data().write(to: f)
        try b.keeper.library.open()
        #expect(try b.keeper.library.books().isEmpty)
        b.keeper.library.close()
        // A file of something else is not ours to use
        try Data("something quite different, and long enough to be looked at".utf8).write(to: f)
        #expect(throws: LibraryProblem.self) { try b.keeper.library.open() }
        #expect(try Data(contentsOf: f).count == 58)
    }
    @Test func strangeSettingsDoNoHarm() throws {
        let b = try Bed()
        var l = Look(); l.size = 9_000; l.zoom = 0; l.margin = .infinity
        #expect(l.sound.size == 48 && l.sound.zoom == 1 && l.sound.margin == 1)
        try b.keeper.library.set(look: l)
        #expect(b.keeper.library.look.size == 48)
        var h = Habits(); h.goal = 0; h.pace = 1
        try b.keeper.library.set(habits: h)
        #expect(b.keeper.library.habits.goal == nil && b.keeper.library.habits.pace == 1_100)
    }
    @Test func twoAppsDoNotShareALibrary() throws {
        let b = try Bed(), o = Keeper(place: b.app, program: program, trash: FolderTrash(folder: b.url))
        #expect(try !o.claim())
        b.keeper.stop()
        #expect(try o.claim())
        o.stop()
    }
    @Test func namesAreSorted() {
        func a(_ s: String) -> String { var x = book(1); x.author = s; return x.sortAuthor }
        #expect(a("Mira Oldwater") == "Oldwater, Mira" && a("Oldwater, Mira") == "Oldwater, Mira" && a("Homer") == "Homer" && a("") == "")
        #expect(book(1, "The Lamp").sortTitle == "Lamp" && book(1, "The ").sortTitle == "The " && book(1, "Theory").sortTitle == "Theory")
    }
}
extension Keeper.Added { var isNew: Bool { if case .new = self { true } else { false } } }
