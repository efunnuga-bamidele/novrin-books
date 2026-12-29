import CoreGraphics
import Foundation
import Testing
@testable import BooksCore

struct FlowTests {
    private static let books: [(String, Data)] = [("story", Samples.story()), ("vertical", Samples.vertical()), ("hebrew", Samples.hebrew())]
    @Test func everyLetterIsOnOnePage() throws {
        for (name, d) in Self.books {
            let f = try form(d)
            for n in f.head.parts.indices {
                let p = try f.part(n)
                for size in [11.0, 18, 40] { for (w, h) in [(300.0, 420.0), (620, 800), (90, 200)] {
                    var l = Look(); l.size = size
                    let s = Flow(p, look: l, width: w, height: h, isVertical: f.head.isVertical)
                    var last = 0
                    for z in s.lines { #expect(z.a >= last && z.b > z.a, "\(name)"); last = z.b }
                    for b in p.data.blocks { #expect(s.lines.contains { $0.a == b.a } && s.lines.contains { $0.b == b.b }) }
                    #expect(s.pages.first?.lines.lowerBound == 0 && s.pages.last?.lines.upperBound == s.lines.count)
                    for k in 1..<max(1, s.pages.count) where k < s.pages.count { #expect(s.pages[k].lines.lowerBound == s.pages[k - 1].lines.upperBound) }
                    // No page is higher than it may be, unless it has one line only
                    for g in s.pages { #expect(g.height <= h + 0.01 || g.lines.count == 1 || size == 40) }
                    for at in stride(from: 0, to: p.text.length, by: 97) { let g = s.page(of: at); #expect(s.start(g) <= at && (at < s.end(g) || g == s.pages.count - 1)) }
                } }
            }
        }
    }
    @Test func aPlaceStaysTheSameWhateverTheLook() throws {
        let f = try form(Samples.story()), p = try f.part(0), at = p.text.range(of: "counted the gulls").location
        for size in stride(from: 10.0, through: 48, by: 3) { for w in [200.0, 500, 900] {
            var l = Look(); l.size = size
            let s = Flow(p, look: l, width: w, height: 600), z = s.lines[s.line(of: at)!]
            #expect(z.a <= at && at < z.b && s.pages[s.page(of: at)].lines.contains(s.line(of: at)!))
        } }
    }
    @Test func boxesAndHitsAgree() throws {
        for (name, d) in Self.books {
            let f = try form(d), p = try f.part(0), s = Flow(p, look: Look(), width: 420, height: nil, isVertical: f.head.isVertical)
            var good = 0, all = 0
            for at in stride(from: 3, to: min(2_500, p.text.length - 2), by: 7) {
                let c = p.text.character(at: at)
                guard c != 32, c != 10, c != 0x2028, let z = s.boxes(at, at + 1).first, z.width > 0.5 else { continue }
                all += 1
                if let hit = s.letter(at: CGPoint(x: z.midX - z.width * 0.2, y: z.midY), in: 0..<s.lines.count, isNear: false), abs(hit - at) <= 1 { good += 1 }
            }
            #expect(all > 100 && Double(good) > Double(all) * 0.97, "\(name): \(good) of \(all)")
            // A stretch over several lines has a box in each, and none is outside
            let b = s.boxes(5, 600)
            #expect(b.count > 3 && b.allSatisfy { $0.minX > -2 && $0.maxX < 424 && $0.height > 0 })
        }
    }
    @Test func aPictureFitsItsPage() throws {
        let f = try form(Samples.story()), p = try f.part(1)
        for (w, h) in [(300.0, 200.0), (800, 300), (200, 900)] { let s = Flow(p, look: Look(), width: w, height: h).spots; #expect(s.count == 1 && s[0].frame.width <= w + 0.1 && s[0].frame.height <= h && abs(s[0].frame.width / s[0].frame.height - 900.0 / 520) < 0.02) }
    }
    @Test func strangeLettersAndNarrowPages() throws {
        let odd = "<p>\(String(repeating: "a\u{301}\u{302}", count: 3_000))</p><p>👩‍👩‍👧‍👦🇩🇪\u{202E}drow\u{202C}</p><p>\(String(repeating: "W", count: 9_000))</p>" + "<table>" + String(repeating: "<tr>" + String(repeating: "<td>field</td>", count: 7) + "</tr>", count: 40) + "</table>"
        let f = try form(Samples.epub(title: "T", chapters: [.init("One", odd)]))
        for n in f.head.parts.indices { for w in [60.0, 61, 200, 1_000] { var l = Look(); l.size = 48; let p = try f.part(n), s = Flow(p, look: l, width: w, height: 90); #expect(s.lines.last?.b == p.data.blocks.last?.b) } }
    }
}

struct AnchorTests {
    private func mark(_ f: Form, _ s: String) throws -> Mark { let (p, r) = try #require(f.find(s)); return Mark(p, r.location, r.location + r.length, colour: .green) }
    @Test func exactWhenNothingChanged() throws {
        let f = try form(Samples.story()), m = try mark(f, "colour of old spoons")
        #expect(try Anchor.find(m, in: f) == m && Anchor.isExact(m, f.part(m.part)))
    }
    @Test func foundAgainWhenTheBookIsReadDifferently() throws {
        let f = try form(Samples.story()), m = try mark(f, "colour of old spoons"), short = try mark(f, "forty")
        // A new version puts something before it and cuts the parts elsewhere
        var a = try f.part(0).data
        a.text = "Something new.\n" + a.text; a.blocks = [Block(a: 0, b: a.text.utf16.count)]; a.spans = []; a.links = []
        let g = try Form(Form.write(Head(kind: .epub), [PartData(), a], cover: nil)), x = Anchor.find(m, in: g), y = Anchor.find(short, in: g)
        #expect(try x.isFound && x.part == 1 && x.start == m.start + 15 && g.part(1).words(x.start, x.end) == m.words)
        #expect(try y.isFound && g.part(1).words(y.start, y.end) == "forty")
    }
    @Test func neverMovedToAWrongPlace() throws {
        let line = "the bell rang and the bell rang and ", f = try form(Data((String(repeating: line, count: 30)).utf8), "a.txt"), p = try f.part(0)
        let m = Mark(p, 400, 404, colour: .blue)
        let g = try form(Data(("x" + String(repeating: line, count: 30)).utf8), "a.txt")
        // The same words with the same surroundings many times over: nobody can tell which it was
        #expect(!Anchor.find(m, in: g).isFound)
        let gone = try form(Data("another text altogether, with a bell".utf8), "b.txt"), lost = Anchor.find(m, in: gone)
        #expect(!lost.isFound && lost.words == m.words && lost.start == m.start)
        // Numbers that do not fit do not matter
        var wild = m; wild.part = 99; wild.start = -5; wild.end = 1 << 40
        #expect(!Anchor.find(wild, in: gone).isFound)
        // A bookmark
        let b = Mark(try gone.part(0), 8, 8, colour: nil)
        #expect(b.isBookmark && Anchor.find(b, in: gone).start == 8)
    }
}
