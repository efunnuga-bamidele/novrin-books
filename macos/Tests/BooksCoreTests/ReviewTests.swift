import Foundation
import PDFKit
import Testing
@testable import BooksCore

/// What a fresh pair of eyes found; each of these failed before.
@Suite struct ReviewTests {
    /// The names of what lies beside a book in the Trash folder can also be its own.
    @Test(arguments: ["Highlights and notes.md", "highlights and Notes.md", "novrin-book.json"]) func aBookNamedLikeTheNotesSurvives(_ name: String) throws {
        let isEpub = name.hasSuffix("json"), b = try Bed(), d = isEpub ? Samples.story() : Data("# Mine\n\nOne and two.".utf8), k = try b.add(name, d)
        var m = mark(try b.keeper.form(k), isEpub ? "yellow coat" : "One and", note: "stay"); m.book = k.id
        _ = try b.keeper.library.add(m)
        let gone = try #require(try b.keeper.remove(k))
        #expect(try FileManager.default.contentsOfDirectory(atPath: gone.path).count == 3)
        guard case .back(let n, 1) = try b.keeper.add(gone) else { Issue.record("did not come back"); return }
        #expect(n.sha == k.sha)
        #expect(try Data(contentsOf: #require(b.keeper.file(n))) == d)
        #expect(try Anchor.find(b.keeper.library.marks(n.id)[0], in: b.keeper.form(n)).isFound)
    }
    @Test func undoNeedsNoTrash() throws {
        let b = try Bed(), k = try b.add("a.txt", Data("One and two.".utf8)), spare = try #require(try b.keeper.remove(k, keepsSpare: true))
        #expect(spare.path.hasPrefix(b.app.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: b.url.appendingPathComponent("bin").path).count == 1)
        guard case .back = try b.keeper.add(spare) else { Issue.record("did not come back"); return }
        try b.again()
        #expect(!FileManager.default.fileExists(atPath: b.app.appendingPathComponent("Undo").path))
    }
    @Test func aLongTitleCanBeRemoved() throws {
        let b = try Bed()
        var k = try b.add("a.txt", Data("One and two.".utf8)); k.title = String(repeating: "ที่", count: 80); try b.keeper.library.update(k)
        #expect(try b.keeper.remove(k) != nil)
    }
    @Test func anEPUBThatIsAFolderIsNamed() throws {
        let b = try Bed(), u = b.url.appendingPathComponent("in/x/Lamp.epub")
        try FileManager.default.createDirectory(at: u.appendingPathComponent("OEBPS"), withIntermediateDirectories: true)
        try Data("<p>x</p>".utf8).write(to: u.appendingPathComponent("OEBPS/c1.xhtml"))
        #expect(Keeper.gather([u]).map(\.lastPathComponent) == ["Lamp.epub"] && Keeper.gather([b.url.appendingPathComponent("in/x")]).map(\.lastPathComponent) == ["Lamp.epub"])
        #expect(Bed.trouble { _ = try b.keeper.add(u) }?.contains("is a folder") == true)
    }
    /// One damaged part in the cache: the form is made again instead of a page that stays empty.
    @Test func aDamagedPartInTheCacheIsMadeAgain() throws {
        let b = try Bed(), k = try b.add("a.epub", Samples.story()), u = b.app.appendingPathComponent("Cache.noindex/forms/\(k.sha).form")
        var d = try Data(contentsOf: u)
        let r = try #require(d.range(of: Data("yellow coat".utf8)))
        d[r.lowerBound] = 34
        try d.write(to: u)
        #expect(try b.keeper.form(k).whole.contains("yellow coat"))
    }
    @Test func wildNumbersInAForgedFolderAreTakenOut() throws {
        let b = try Bed(), k = try b.add("a.txt", Data("One and two.".utf8)), out = b.url.appendingPathComponent("in/forged")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var s = Keeper.Slip(book: k, place: nil, marks: [], collections: [])
        s.book.file = "n.txt"; s.book.number = 1e300; s.book.title = String(repeating: "long ", count: 200_000); s.book.added = Date(timeIntervalSince1970: 1e300)
        var m = mark(try b.keeper.form(k), "One and", note: "mine"); m.part = .max; m.end = .max; m.words = ""; m.made = Date(timeIntervalSince1970: -1e300)
        s.marks = [m]
        try Data("Another text.".utf8).write(to: out.appendingPathComponent("n.txt"))
        try JSONEncoder().encode(s).write(to: out.appendingPathComponent(Keeper.slip))
        guard case .back(let n, 1) = try b.keeper.add(out) else { Issue.record("not taken"); return }
        let x = try b.keeper.library.marks(n.id)[0]
        #expect(n.number == nil && n.title.count <= 1_000 && x.part < 200_000 && x.note == "mine" && x.made > Date(timeIntervalSince1970: 0))
        // A link instead of the file leads out of the folder
        try FileManager.default.removeItem(at: out.appendingPathComponent("n.txt"))
        try FileManager.default.createSymbolicLink(at: out.appendingPathComponent("n.txt"), withDestinationURL: b.file("secret.txt", Data("Secret.".utf8)))
        #expect(Bed.trouble { _ = try b.keeper.add(out) } == "The folder is damaged.")
    }
    @Test func signsAndPointsDoNotMatter() throws {
        let b = try Bed()
        let a = try b.add("a.txt", Data("“I don’t know,” she said. A well\u{2011}known lamp.".utf8))
        let h = try b.add("h.txt", Data("यह एक हिन्दी वाक्य है और किताब यहाँ है।".utf8))
        let i = try b.add("i.txt", Data("בְּרֵאשִׁית בָּרָא".utf8))
        func ids(_ q: String) throws -> [Int64] { try b.keeper.find(Question(q)).map(\.book) }
        #expect(try ids("don't") == [a.id] && ids("don’t know") == [a.id] && ids("“don't know”") == [a.id] && ids("well-known") == [a.id])
        #expect(try ids("हिन्दी") == [h.id] && ids("किताब") == [h.id])
        #expect(try ids("בראשית") == [i.id])
        let f = try b.keeper.form(a), x = try #require(Search.inside(f, "\"I don't know").first)
        #expect(try f.part(0).words(x.place.at, x.end) == "“I don’t know")
        // Where a line ends in a PDF
        let p = try b.add("p.pdf", Samples.pdf(title: "T", pages: 1)), g = try b.keeper.form(p), t = try g.part(0).text
        let n = t.range(of: "\n", options: [], range: NSRange(location: 200, length: t.length - 200)).location, words = t.substring(with: NSRange(location: n - 8, length: 16))
        #expect(Search.inside(g, words.replacingOccurrences(of: "\n", with: " ")).contains { $0.place.at == n - 8 })
    }
    @Test func theSameWordsElsewhereAreNotTaken() throws {
        let one = try form(Data("Ada came home late. She never said another word about it. Then the ferry left.".utf8), "a.txt")
        let two = try form(Data("Ada came home late. She did not speak. Years later Tomas laughed: never said another word about it, he told the baker.".utf8), "a.txt")
        #expect(!Anchor.find(mark(one, "never said another word about it"), in: two).isFound)
    }
    @Test func aFieldWithoutARowIsRead() throws {
        for t in ["<table><td>alpha</td><td>beta</td></table><p>gamma</p>", "<td>alpha</td><td>beta</td>gamma", "<table><tbody><td>alpha<table><td>beta</table></table>gamma", String(repeating: "<div>", count: 199) + "<table><td>alpha<td>beta</table>gamma"] {
            let f = try form(Data("<html><body>\(t)</body></html>".utf8), "a.html")
            for w in ["alpha", "beta", "gamma"] { #expect(f.whole.contains(w), "\(t.suffix(60))") }
        }
    }
    @Test func aLongTableIsCutBetweenItsRows() throws {
        let rows = (0..<20_000).map { "<tr><td>row \($0)</td><td>value</td></tr>" }.joined(), f = try form(Data("<html><body><table>\(rows)</table></body></html>".utf8), "a.html")
        #expect(f.head.parts.count > 3 && f.head.parts.allSatisfy { $0.length < Limits.part + 1_000 })
        for n in f.head.parts.indices { #expect(try f.part(n).data.blocks.first?.cell?.column == 0) }
        #expect(f.whole.contains("row 19999"))
    }
    /// A program that ends at once is not a helper, and no book gets the blame.
    @Test func aHelperThatDiesIsNotTheFaultOfTheBook() throws {
        let h = ReaderHost(program: URL(fileURLWithPath: "/usr/bin/true"))
        defer { h.stop() }
        #expect(throws: NoHelper.self) { _ = try h.form(Data("A small book.".utf8), name: "a.txt") }
    }
    /// The box of a word must hold its own ink and no other: far down the page, after signs that count double, turned and cut.
    @Test(arguments: [(0, false), (90, false), (180, false), (270, true), (0, true)]) func theBoxesOfAPDFHoldTheirWords(_ turn: Int, _ isCut: Bool) throws {
        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), words = ["second", "after", "office", "שלום", "thirty"]
        var lines = (0..<33).map { "Line \($0) stands here with plain words" }
        lines[1] = "a second line"; lines[8] = "😀😀 and 𝒳𝒴 stand after them"; lines[14] = "the office is fluffy"; lines[20] = "here is שלום in it"; lines[30] = "line thirty of all"
        for w in words {
            let made = try #require(PDFDocument(data: Samples.page(lines, ink: [w: red]))), one = try #require(made.page(at: 0))
            one.rotation = turn
            if isCut { one.setBounds(CGRect(x: 40, y: 30, width: 370, height: 750), for: .cropBox) }
            let again = try #require(made.dataRepresentation()), d = try #require(PDFDocument(data: again)), p = try #require(d.page(at: 0))
            let text = Sheets.text(p) as NSString, g = try #require(Drawing(wire: Sheets.page(d, 0, width: 1_000))), r = text.range(of: w)
            #expect(g.boxes.count == text.length && r.location != NSNotFound, "\(w)")
            guard r.location != NSNotFound else { continue }
            let boxes = g.boxes[r.location..<r.location + r.length], data = try #require(g.image.dataProvider?.data), b = try #require(CFDataGetBytePtr(data)), row = g.image.bytesPerRow
            var own = 0, held = 0, others = 0
            for y in 0..<g.image.height { for x in 0..<g.image.width {
                let q = y * row + x * 4, c = [b[q], b[q + 1], b[q + 2]].sorted()
                // Pure red or dark; the pictures of the signs have other colours
                guard c[1] < 60, c[2] > 200 || c[2] < 90 else { continue }
                let isOwn = c[2] > 200, isIn = boxes.contains { $0.insetBy(dx: -0.001, dy: -0.001).contains(CGPoint(x: (Double(x) + 0.5) / Double(g.image.width), y: (Double(y) + 0.5) / Double(g.image.height))) }
                if isOwn { own += 1; if isIn { held += 1 } } else if isIn { others += 1 }
            } }
            #expect(own > 50 && held * 100 >= own * 97 && others * 100 <= own * 3, "\(w): \(held) of \(own), others \(others)")
        }
    }
    @Test func joinedLettersAreFound() throws {
        let f = try form(Samples.page(["The office is fluffy"]), "a.pdf")
        #expect(Search.inside(f, "office").count == 1 && Search.inside(f, "fluffy").count == 1 && f.whole.contains("The office is fluffy"))
    }
    @Test func aWordWithNothingAroundItIsNotGuessed() throws {
        let one = try form(Samples.page(["Moby"]), "a.pdf")
        var m = mark(one, "Moby")
        let other = try form(Data("Then came Moby at last".utf8), "a.txt")
        #expect(!Anchor.find(m, in: other).isFound)
        // The same short page, only read by another version
        m.print = "older"
        #expect(Anchor.find(m, in: one).isFound)
    }
    @Test func theLowestNumberInAListIsNoCrash() throws {
        for v in ["-9223372036854775808", "9223372036854775807", "-1", "1e9"] { #expect(try form(Data("<ol start='\(v)'><li value='\(v)'>one</li><li>two</li></ol>".utf8), "a.html").whole.contains("two")) }
    }
}
