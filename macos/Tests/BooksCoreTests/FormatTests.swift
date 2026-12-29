import Foundation
import PDFKit
import Testing
@testable import BooksCore

private func one(_ body: String, more: [(String, Data)] = [], html: String = "") throws -> Form { try form(Samples.epub(title: "T", chapters: [.init("One", body)], html: html, more: more)) }

struct EpubTests {
    @Test func aStoryIsReadWhole() throws {
        let f = try form(Samples.story()), h = f.head
        #expect(h.title == "The Lamp at Orrin Head" && h.authors == ["Mira Oldwater"] && h.series == "The Orrin Tales" && h.number == 1 && h.year == "2026" && h.language == "en")
        #expect(h.contents.map(\.title) == ["The Morning Ferry", "Eleven Rooms", "The Twelfth Door", "Low Tide", "The Keeper’s Book", "Four Hundred and Twelve"])
        #expect(h.contents.map(\.place) == (0..<6).map { Place($0, 0) } && f.cover != nil)
        #expect(f.ink("Not before the island") == .italic && f.ink("yellow coat") == .bold && f.ink("The ferry left") == [])
        #expect(f.block("The Morning Ferry")?.heading == 2 && f.block("Whoever keeps")?.left == 2 && f.block("Wind the clock")?.marker == "•")
        let x = try f.part(1).data.pictures.first
        #expect(x?.name == "OEBPS/images/hills.png" && x?.width == 900 && x?.height == 520 && x?.alt.hasPrefix("Hills") == true)
        #expect(f.block("three strokes")?.cell == .init(row: f.block("three strokes")!.cell!.row, column: 1, columns: 3, wide: 1))
        // The number above the line leads to the note, and its end is known
        let note = try #require(try f.part(0).data.links.first), t = try f.part(0)
        #expect(note.isNote == true && t.words(note.a, note.b) == "1" && t.words(note.to!.at, note.end!).hasPrefix("Her aunt numbered") && t.words(note.to!.at, note.end!).hasSuffix("drawing of a key."))
        let l = try f.part(1).data.links
        #expect(l[0].to == Place(0, 0) && l[0].isNote == nil && l[1].web == "https://example.org/lamps" && l[1].to == nil)
    }
    @Test func theOldKindHasItsContentsToo() throws {
        let f = try form(Samples.simple(2, title: "Old", author: "A"))
        #expect(f.head.contents.count == 6 && f.head.contents[5].place == Place(5, 0))
    }
    @Test func stylesCount() throws {
        let f = try form(Samples.epub(title: "T", chapters: [.init("One", "<p class=\"shout\">loud</p><p class=\"away\">secret</p><p class=\"mid\">middle</p><p style=\"font-style:italic; margin-left: 2em\">slanted</p><div class='x'><p>inner</p></div><p>plain</p>")], more: [("OEBPS/style/main.css", Data("/* p { display:none } */ @import 'http://x.org/a.css'; @media print { p { display: none } } @font-face { src: url(a.ttf) } .shout{font-weight:bold}.away{display:none}.mid{text-align:center} div.x > p, h9 { text-align: right } p:first-child { display: none } body p { text-indent: 2em }".utf8))]))
        #expect(f.ink("loud") == .bold && !f.whole.contains("secret") && f.block("middle")?.align == .center && f.ink("slanted") == .italic && f.block("slanted")?.left == 2 && f.block("inner")?.align == .right && f.block("plain")?.align == nil && f.block("plain")?.first == 2)
    }
    @Test func protectionIsNamedAndLeftAlone() {
        func list(_ way: String, _ what: String) -> (String, Data) { ("META-INF/encryption.xml", Data("<encryption xmlns:enc=\"http://www.w3.org/2001/04/xmlenc#\"><enc:EncryptedData><enc:EncryptionMethod Algorithm=\"\(way)\"/><enc:CipherData><enc:CipherReference URI=\"\(what)\"/></enc:CipherData></enc:EncryptedData></encryption>".utf8)) }
        func with(_ m: (String, Data)...) -> String { trouble(Samples.epub(title: "T", chapters: [.init("One", "<p>a</p>")], more: m)) }
        let aes = "http://www.w3.org/2001/04/xmlenc#aes128-cbc", page = "OEBPS/text/c1.xhtml"
        #expect(with(list(aes, page), ("META-INF/rights.xml", Data("<r/>".utf8))).contains("protection by Adobe"))
        #expect(with(list(aes, page)).contains("copy protection"))
        #expect(with(("META-INF/sinf.xml", Data("<r/>".utf8))).contains("by Apple"))
        #expect(with(("META-INF/license.lcpl", Data("{}".utf8))).contains("Readium"))
        // Disguised fonts are no protection of the book; a page disguised that way is odd enough
        #expect(with(list("http://www.idpf.org/2008/embedding", "OEBPS/fonts/a.otf")) == "")
        #expect(with(list("http://www.idpf.org/2008/embedding", page)).contains("copy protection"))
    }
    @Test func brokenPagesDoNotStopTheRest() throws {
        var d = Samples.epub(title: "T", chapters: [.init("One", "<p>first</p>"), .init("Two", "<p>\(String(repeating: "second words ", count: 60))</p>"), .init("Three", "<p>third</p>")])
        // One packed page gets other bytes
        let r = try #require(d.range(of: Data("OEBPS/text/c2.xhtml".utf8)))
        for k in 40..<60 { d[r.upperBound + k] ^= 0x5A }
        let f = try form(d)
        #expect(f.whole.contains("first") && f.whole.contains("third") && !f.whole.contains("second") && f.head.notices.first?.contains("1 of 3") == true)
    }
    @Test func wrongMarkupIsReadAsWellAsPossible() throws {
        let f = try one("<p>one<p>two <b>bold <i>both</b> after</i></div></p></zzz><p>a < b &amp; c &nbsp;&unknown; &#8211; &#x2014;</p><br><p>x<br/>y</p><ul><li>eins<li>zwei</ul><p/><p>end")
        #expect(f.block("one")!.b == f.block("one")!.a + 3 && f.ink("both").contains(.bold) && f.whole.contains("a < b & c \u{A0}&unknown; – —") && f.whole.contains("x\u{2028}y") && f.block("zwei")?.marker == "•" && f.whole.hasSuffix("end"))
    }
    @Test func rightToLeftAndVertical() throws {
        let v = try form(Samples.vertical()), h = try form(Samples.hebrew())
        #expect(v.head.isVertical && v.head.isRTL && h.head.isRTL && !h.head.isVertical && h.block("הסירה")?.isRTL == true && v.block("朝の港")?.isRTL == nil)
        // A line break between two Japanese signs is no space
        #expect(try one("<p>朝の\n港には one\ntwo</p>").whole.contains("朝の港には one two"))
    }
    @Test func smallThings() throws {
        let f = try one("<p>H<sub>2</sub>O, <ruby>港<rp>[</rp><rt>みなと</rt><rp>]</rp></ruby> <q>so</q> <code>x  y</code></p><pre>a  b\n\tc</pre><ol start=\"3\"><li>three</li><li>four</li></ol><svg><title>no</title><text>nor this</text></svg><svg><image xlink:href=\"../images/p.png\"/></svg><p hidden=\"\">gone</p><script>var a = '<p>evil</p>';</script><p>after</p>", more: [("OEBPS/images/p.png", Samples.picture(1, 30, 20))])
        #expect(f.ink("2") == .lowered && f.whole.contains("港(みなと)") && f.whole.contains("“so”") && f.whole.contains("a  b\u{2028}    c") && f.block("three")?.marker == "3." && f.block("four")?.marker == "4.")
        #expect(!f.whole.contains("nor this") && !f.whole.contains("gone") && !f.whole.contains("evil") && f.whole.contains("[Drawing]") && f.whole.contains("after"))
        #expect(try f.part(0).data.pictures.count == 1)
    }
    @Test func longPartsAreCutWithoutLosingAnything() throws {
        var d = Samples.Dice(1)
        let words = (0..<400).map { "<p id=\"p\($0)\">n\($0)n \(Samples.paragraph(&d, 6))</p>" }.joined() + "<p>\(String(repeating: "endless ", count: 6_000))</p><p><a href=\"#p399\">leap</a></p>"
        let f = try one(words)
        #expect(f.head.parts.count > 2 && f.head.parts.allSatisfy { $0.length < 70_000 })
        for n in 0..<400 { #expect(f.find("n\(n)n") != nil) }
        #expect(f.whole.components(separatedBy: "endless").count == 6_001)
        let (p, r) = try #require(f.find("leap")), l = try #require(p.link(at: r.location)?.to)
        #expect(try f.part(l.part).words(l.at, l.at + 5) == "n399n")
    }
}

struct PlainTests {
    @Test func textIsJoinedAndHasChapters() throws {
        let t = "THE BOOK\n\nChapter 1\n\n" + (0..<8).map { _ in "This line was broken after some sixty letters to fit an old screen,\nand this one goes on with the same sentence until it ends right here.\nShort end.\n\n" }.joined() + "Chapter II: Rain\n\nPart of me knew it.\n"
        let f = try form(Data(t.utf8), "a.txt")
        #expect(f.whole.contains("an old screen, and this one") && f.head.contents.map(\.title) == ["Chapter 1", "Chapter II: Rain"] && f.block("Part of me")?.heading == nil && f.head.title == "a")
        // Lines that are paragraphs stay such
        #expect(try form(Data("one\ntwo\nthree".utf8), "b.txt").part(0).data.blocks.count == 3)
        #expect(try form(Data([0x67, 0x72, 0xFC, 0x6E]), "c.txt").whole == "grün" && form("grün".data(using: .utf16)!, "d.txt").whole == "grün")
    }
    @Test func markdown() throws {
        let f = try form(Data("---\ntitle: My Notes\n---\n# Top\n\nSome *soft* and **loud** `code` words, snake_case_name, 2 * 3 * 4.[^a]\n\n- one\n- two\n  - inner\n\n1. first\n2. second\n\n> said\n> so\n\n```\nlet x = 1 < 2\n```\n\nSecond\n---\n\n[site](https://example.org/a_b) [up](#top) ![pic](x.png)\n\n[^a]: The note.\n".utf8), "n.md")
        #expect(f.head.title == "My Notes" && f.head.contents.map(\.title) == ["Top", "Second"])
        #expect(f.ink("soft") == .italic && f.ink("loud") == .bold && f.ink("code") == .mono && f.whole.contains("snake_case_name, 2 * 3 * 4.") && f.block("inner")?.left ?? 0 > f.block("one")?.left ?? 9 && f.block("second")?.marker == "2." && f.block("said so")?.left == 2 && f.whole.contains("let x = 1 < 2") && f.whole.contains("[Picture: pic]"))
        let l = try f.part(0).data.links
        #expect(l.contains { $0.isNote == true } && l.contains { $0.web == "https://example.org/a_b" } && l.contains { $0.to == Place(0, 0) })
    }
    @Test func html() throws {
        let f = try form(Data("<html><head><title>A Page</title><style>.r{text-align:right}</style></head><body><h1>Head</h1><p class=r>right<p>next <img src=http://x.org/track.gif alt=dot> <a href='javascript:alert(1)'>js</a> <a href='file:///etc/passwd'>f</a></body></html>".utf8), "p.html")
        #expect(f.head.title == "A Page" && f.block("right")?.align == .right && f.whole.contains("[Picture: dot]"))
        #expect(try f.part(0).data.links.isEmpty && f.part(0).data.pictures.isEmpty)
    }
    @Test func otherFormatsAreNamed() {
        #expect(trouble(Data(count: 60) + Data("BOOKMOBI".utf8) + Data(count: 50), "a.bin").contains("Kindle"))
        #expect(trouble(Data("<acsm>".utf8), "a.acsm").contains("Adobe") && trouble(Data("AT&TFORM1234".utf8), "a.txt").contains("DjVu") && trouble(Data("{\\rtf1 }".utf8), "a.txt").contains("RTF"))
        #expect(trouble(Samples.zip([("a.jpg", Data([1]))]), "a.cbz").contains("comic") && trouble(Data("hello".utf8), "a.epub").contains("something else") && trouble(Data(), "a.txt").contains("empty") && trouble(Data([0, 1, 2]), "a.txt").contains("does not know") && trouble(Data("abc".utf8), "a.docx").contains("Word"))
    }
}

/// Books that mean harm, or are only very odd. None may run for ever, crash, or bring in what is not in them.
struct HostileTests {
    @Test func nothingFromOutside() throws {
        let f = try one("<p><img src=\"http://evil.example/a.png\" alt=\"far\"/><img src=\"file:///etc/passwd\"/><img src=\"../../../../../../etc/passwd\" alt=\"up\"/><img src=\"//evil.example/b.png\"/></p><iframe src=\"http://evil.example\">frame</iframe><object data=\"http://evil.example/x.swf\">old</object><p><a href=\"javascript:alert(1)\">js</a> <a href=\"data:text/html,x\">data</a> <a href=\"file:///etc\">file</a> <a href=\"https://user:pw@evil.example/\">trick</a> <a href=\"x-apple.systempreferences:\">app</a></p>")
        #expect(try f.part(0).data.pictures.isEmpty && f.part(0).data.links.isEmpty && f.whole.contains("[Picture: up]") && !f.whole.contains("root:"))
    }
    @Test func entitiesDoNotGrow() throws {
        let laughs = "<!DOCTYPE html [<!ENTITY a \"haha\"><!ENTITY b \"&a;&a;&a;&a;&a;&a;&a;&a;\"><!ENTITY x SYSTEM \"file:///etc/passwd\">]><html><body><p>&b;&x;ok</p></body></html>"
        let f = try form(Samples.epub(title: "T", chapters: [.init("One", "")], more: [("OEBPS/text/c1.xhtml", Data(laughs.utf8))]))
        #expect(f.whole == "&b;&x;ok")
    }
    // Each of these made some reader slow or fall over
    @Test(.timeLimit(.minutes(3)), arguments: ["<!--", "<![CDATA[", "<?a", "<a b='", "<div>", "</div>", "<p><b><i>", "<table><tr><td>", "<ul><li>", "&amp;", "&", "<", "<script>", "<a href='#x'>1", "<sup><a href='#n1'>1</a></sup><p id='n1'>", "<svg>", "]]>", "<br>", " \n", "<title>", "\u{301}", "<q>", "<h1>x"])
    func oddMarkup(_ s: String) { _ = trouble(Samples.epub(title: "T", chapters: [.init("One", String(repeating: s, count: 400_000 / max(1, s.utf8.count / 4)))])) }
    @Test(.timeLimit(.minutes(3)), arguments: ["*", "_a", "`", "[", "![](", "[^", "> ", "- ", "#", "~~", "\\", "<", "    x\n", "- a\n\n", "|"])
    func oddMarkdown(_ s: String) { _ = trouble(Data(String(repeating: s, count: 300_000).utf8), "a.md") }
    @Test(.timeLimit(.minutes(3)), arguments: ["Chapter 1\n\n", "\n", " ", "a", "\u{202E}"])
    func oddText(_ s: String) { _ = trouble(Data(String(repeating: s, count: 1_000_000).utf8), "a.txt") }
    @Test(.timeLimit(.minutes(3)), arguments: ["{", "a{", "}", "/*", "@media{", "p,", "a ", "a>", ".x", "@media screen{", "p{margin:", ";"])
    func oddStyles(_ s: String) { _ = trouble(Samples.epub(title: "T", chapters: [.init("One", "<p>x</p>")], more: [("OEBPS/style/main.css", Data(String(repeating: s, count: 400_000).utf8))])) }
    @Test(.timeLimit(.minutes(2))) func manyRulesAndManyElements() throws {
        let css = (0..<10_000).map { "div div div .a\($0 % 7) p.b { font-style: italic }" }.joined()
        let body = String(repeating: "<div class=\"a1\">", count: 150) + String(repeating: "<p class=\"b\">x</p>", count: 20_000)
        #expect(try form(Samples.epub(title: "T", chapters: [.init("One", body)], more: [("OEBPS/style/main.css", Data(css.utf8))])).length > 20_000)
    }
    @Test(.timeLimit(.minutes(2))) func bombsAreCounted() {
        // 200 MB of nothing in 200 kB
        let d = Samples.epub(title: "T", chapters: [.init("One", "<p>x</p>")], more: [("OEBPS/text/c1.xhtml", Data(repeating: 32, count: 200 << 20))])
        #expect(d.count < 2 << 20)
        #expect(trouble(d).contains("larger than"))
        // Many parts that together are too much
        let part = Data(repeating: 97, count: 20 << 20)
        #expect(!trouble(Samples.epub(title: "T", chapters: (0..<5).map { .init("C\($0)", "") }, more: (1...5).map { ("OEBPS/text/c\($0).xhtml", part) })).isEmpty)
    }
    @Test func brokenContainers() throws {
        let good = Samples.simple(1, title: "G", author: "A", chapters: 2, paragraphs: 3)
        var d = Samples.Dice(5)
        // Cut and changed anywhere: a book or a reason, never a crash
        for n in stride(from: 0, to: good.count, by: max(1, good.count / 60)) { _ = trouble(good.prefix(n)) }
        for _ in 0..<400 { var b = good; for _ in 0..<(1 + d.roll(12)) { b[d.roll(b.count)] = UInt8(d.roll(256)) }; _ = trouble(b) }
        // The list of contents at the end is where the numbers are
        for _ in 0..<600 { var b = good; for _ in 0..<3 { b[b.count - 1 - d.roll(1_200)] = UInt8(d.roll(256)) }; _ = trouble(b) }
        #expect(trouble(Samples.zip([("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path='../../x.opf'/></rootfiles></container>".utf8))])).contains("no list"))
    }
    @Test func aFormThatLiesIsNotBelieved() throws {
        let good = try Convert.form(Samples.story(), name: "s.epub")
        var d = Samples.Dice(8), read = 0
        for _ in 0..<300 {
            var b = good
            for _ in 0..<3 { b[d.roll(min(b.count, 60_000))] = UInt8(48 + d.roll(10)) }
            guard let f = try? Form(b) else { continue }
            for n in f.head.parts.indices { if let p = try? f.part(n) { read += 1; _ = Flow(p, look: Look(), width: 400, height: 500) } }
        }
        #expect(read > 0)
    }
}
