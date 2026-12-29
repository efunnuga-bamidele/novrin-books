#if DEBUG
import AppKit
import CoreText
import Foundation
import PDFKit

/// Invented books, for tests, the demo and pictures of the window. Every word here was made up for this app.
public enum Samples {
    /// The same numbers each time.
    public struct Dice { var x: UInt64; public init(_ s: Int) { x = UInt64(bitPattern: Int64(s)) &* 0x9E37_79B9_7F4A_7C15 | 1 }; public mutating func roll(_ n: Int) -> Int { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Int(x % UInt64(n)) } }
    private static let nouns = "harbour lantern orchard ledger river window letter kettle bridge garden ferry winter map tower bell road tide baker clock sparrow cellar field engine storm thread".split(separator: " ")
    private static let verbs = "carried watched remembered followed opened mended counted crossed painted folded heard found lost measured warmed".split(separator: " ")
    private static let kinds = "quiet narrow salted patient crooked early copper distant hollow gentle stubborn blue forgotten bright".split(separator: " ")
    public static func sentence(_ d: inout Dice) -> String {
        func n() -> String { "the \(kinds[d.roll(kinds.count)]) \(nouns[d.roll(nouns.count)])" }
        var s = n() + " \(verbs[d.roll(verbs.count)]) " + n()
        if d.roll(2) == 0 { s += ", and " + n() + " \(verbs[d.roll(verbs.count)]) " + n() }
        return s.prefix(1).uppercased() + s.dropFirst() + "."
    }
    public static func paragraph(_ d: inout Dice, _ n: Int = 5) -> String { (0..<max(1, n)).map { _ in sentence(&d) }.joined(separator: " ") }

    public struct Chapter { public var title: String, body: String; public init(_ t: String, _ b: String) { (title, body) = (t, b) } }
    public static let css = "p { margin: 0; text-indent: 1.4em } p.first { text-indent: 0 } .shout { font-weight: bold } .away { display: none } .mid { text-align: center; text-indent: 0; margin: 1em 0 } h2 { margin-top: 2em }"

    static func page(_ title: String, _ body: String, head: String = "", html: String = "") -> String {
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!DOCTYPE html>\n<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" \(html)><head><title>\(title)</title><link rel=\"stylesheet\" type=\"text/css\" href=\"../style/main.css\"/>\(head)</head><body>\(body)</body></html>"
    }
    /// An EPUB from its pages. `more` adds or replaces files in it.
    public static func epub(title: String, author: String = "Mira Oldwater", chapters: [Chapter], meta: String = "", spine: String = "", html: String = "", isOld: Bool = false, cover: Data? = nil, more: [(String, Data)] = [], items: String = "") -> Data {
        var parts: [(name: String, data: Data)] = [("mimetype", Data("application/epub+zip".utf8)), ("META-INF/container.xml", Data("<?xml version=\"1.0\"?><container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OEBPS/book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>".utf8))]
        var manifest = "", list = "", nav = "", ncx = ""
        for (n, c) in chapters.enumerated() {
            let f = "text/c\(n + 1).xhtml"
            parts.append(("OEBPS/" + f, Data(page(c.title, (c.title.isEmpty ? "" : "<h2 id=\"top\">\(c.title)</h2>") + c.body, html: html).utf8)))
            manifest += "<item id=\"c\(n + 1)\" href=\"\(f)\" media-type=\"application/xhtml+xml\"/>"
            list += "<itemref idref=\"c\(n + 1)\"/>"
            if !c.title.isEmpty { nav += "<li><a href=\"\(f)#top\">\(c.title)</a></li>"; ncx += "<navPoint id=\"n\(n)\" playOrder=\"\(n + 1)\"><navLabel><text>\(c.title)</text></navLabel><content src=\"\(f)\"/></navPoint>" }
        }
        if let c = cover { parts.append(("OEBPS/images/cover.png", c)); manifest += "<item id=\"cover-img\" href=\"images/cover.png\" media-type=\"image/png\" properties=\"cover-image\"/>" }
        if isOld { manifest += "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"; parts.append(("OEBPS/toc.ncx", Data("<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\"><navMap>\(ncx)</navMap></ncx>".utf8))) } else {
            manifest += "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>"; parts.append(("OEBPS/nav.xhtml", Data("<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><h1>Contents</h1><ol>\(nav)</ol></nav></body></html>".utf8)))
        }
        parts.append(("OEBPS/style/main.css", Data(css.utf8)))
        parts.append(("OEBPS/book.opf", Data("<?xml version=\"1.0\"?><package xmlns=\"http://www.idpf.org/2007/opf\" version=\"\(isOld ? "2.0" : "3.0")\" unique-identifier=\"id\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:opf=\"http://www.idpf.org/2007/opf\"><dc:identifier id=\"id\">\(title)</dc:identifier><dc:title>\(title)</dc:title><dc:creator>\(author)</dc:creator><dc:language>en</dc:language><dc:date>2026-05-01</dc:date>\(meta)</metadata><manifest>\(manifest)\(items)</manifest><spine\(isOld ? " toc=\"ncx\"" : "") \(spine)>\(list)</spine></package>".utf8)))
        for m in more { if let k = parts.firstIndex(where: { $0.name == m.0 }) { parts[k].data = m.1 } else { parts.append((m.0, m.1)) } }
        return try! Zip.write(parts) { !$0.hasSuffix(".png") && $0 != "mimetype" }
    }
    public static func zip(_ parts: [(name: String, data: Data)]) -> Data { try! Zip.write(parts) }

    /// A picture of coloured hills.
    public static func picture(_ seed: Int, _ w: Int = 600, _ h: Int = 400, words: String? = nil) -> Data {
        var d = Dice(seed)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let hue = Double(d.roll(100)) / 100
        func colour(_ s: Double, _ b: Double, _ k: Double = 0) -> CGColor { NSColor(hue: (hue + k).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor }
        c.setFillColor(colour(0.25, 0.95)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(colour(0.5, 1, 0.12)); c.fillEllipse(in: CGRect(x: w * (20 + d.roll(50)) / 100, y: h * 55 / 100, width: w / 5, height: w / 5))
        for k in 0..<4 {
            c.setFillColor(colour(0.45 + Double(k) * 0.1, 0.75 - Double(k) * 0.15))
            let y = Double(h) * (0.55 - Double(k) * 0.12), p = CGMutablePath()
            p.move(to: .zero); p.addLine(to: CGPoint(x: 0, y: y))
            p.addCurve(to: CGPoint(x: Double(w), y: y * (0.7 + Double(d.roll(60)) / 100)), control1: CGPoint(x: Double(w) * 0.3, y: y + Double(d.roll(h / 4))), control2: CGPoint(x: Double(w) * 0.6, y: y - Double(d.roll(h / 5))))
            p.addLine(to: CGPoint(x: w, y: 0)); p.closeSubpath()
            c.addPath(p); c.fillPath()
        }
        if let words {
            let s = CTFramesetterCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: NSFont(name: "Georgia-Bold", size: Double(w) / 9)!, .foregroundColor: colour(0.8, 0.25)]))
            CTFrameDraw(CTFramesetterCreateFrame(s, CFRange(), CGPath(rect: CGRect(x: w / 12, y: h / 2, width: w * 10 / 12, height: h * 45 / 100), transform: nil), nil), c)
        }
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }

    /// A PDF with real text, an outline and links.
    public static func pdf(title: String, pages: Int, password: String? = nil, mayCopy: Bool = true) -> Data {
        let out = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 600)
        var info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextAuthor: "Tomas Reed"]
        if let password { info[kCGPDFContextUserPassword] = password; info[kCGPDFContextOwnerPassword] = password + "x" }
        if !mayCopy { info[kCGPDFContextOwnerPassword] = "owner"; info[kCGPDFContextAllowsCopying] = false }
        let c = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, info as CFDictionary)!
        var d = Dice(7)
        for n in 1...pages {
            c.beginPDFPage(nil)
            let t = NSMutableAttributedString(string: "Page \(n) of \(title)\n\n", attributes: [.font: NSFont(name: "Georgia-Bold", size: 18)!])
            t.append(NSAttributedString(string: paragraph(&d, 9) + "\n\n" + paragraph(&d, 7), attributes: [.font: NSFont(name: "Georgia", size: 13)!]))
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(t), CFRange(), CGPath(rect: box.insetBy(dx: 44, dy: 50), transform: nil), nil), c)
            if n == 1 { c.setURL(URL(string: "https://example.org/pdf")! as CFURL, for: CGRect(x: 44, y: 20, width: 100, height: 20)) }
            c.endPDFPage()
        }
        c.closePDF()
        // PDFKit writes no locks of the kind made above
        guard password == nil, mayCopy, let from = PDFDocument(data: out as Data) else { return out as Data }
        let p = PDFDocument()
        for n in 0..<pages { p.insert(from.page(at: n)!, at: n) }
        p.documentAttributes = from.documentAttributes
        let root = PDFOutline()
        for (k, n) in stride(from: 0, to: pages, by: 3).enumerated() { let o = PDFOutline(); o.label = "Section \(k + 1)"; o.destination = PDFDestination(page: p.page(at: n)!, at: NSPoint(x: 0, y: 600)); root.insertChild(o, at: k) }
        p.outlineRoot = root
        return p.dataRepresentation()!
    }

    /// One page of a PDF, each line as given; `ink` colours the words it knows.
    public static func page(_ lines: [String], font: String = "HoeflerText-Regular", ink: [String: CGColor] = [:]) -> Data {
        let out = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 800)
        let c = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, nil)!
        c.beginPDFPage(nil)
        for (n, l) in lines.enumerated() {
            let t = NSMutableAttributedString(string: l, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, 14, nil), .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
            for (w, i) in ink { let r = (l as NSString).range(of: w); if r.location != NSNotFound { t.addAttribute(.init(kCTForegroundColorAttributeName as String), value: i, range: r) } }
            c.textPosition = CGPoint(x: 50, y: 750 - Double(n) * 22)
            CTLineDraw(CTLineCreateWithAttributedString(t), c)
        }
        c.endPDFPage()
        c.closePDF()
        return out as Data
    }

    /// A story with everything a reader must show.
    public static func story() -> Data {
        var d = Dice(3)
        func more(_ n: Int) -> String { (0..<n).map { _ in "<p>\(paragraph(&d, 4 + d.roll(4)))</p>" }.joined() }
        let one = """
        <p class="first">The ferry left at six, as it had left every morning since the bridge was closed, and Ada Venn stood at the rail with a letter she had not opened. <i>Not before the island</i>, her aunt had written on the envelope<sup><a epub:type="noteref" href="#n1">1</a></sup>, and Ada had always done what envelopes told her.</p>
        <p>The water was the colour of old spoons. A man in a <b>yellow coat</b> counted the gulls aloud and lost his place at forty, and began again without any sign of regret.</p>
        <p>“You are going to the lighthouse,” he said. It was not a question.</p><p>“To the house beside it,” said Ada. “The light has been out for years.”</p><p>“That is what they say on the mainland,” said the man, and began again at one.</p>
        \(more(9))<hr/>\(more(8))
        <aside epub:type="footnote" id="n1"><p>Her aunt numbered all her envelopes. This was the last of four hundred and twelve, and the only one with a drawing of a key.</p></aside>
        """
        let two = """
        <p class="first">The house had eleven rooms and twelve doors. <a href="c1.xhtml#top">On the ferry</a> nobody had mentioned that.</p>
        <p class="mid"><img src="../images/hills.png" alt="Hills behind the lighthouse at evening"/></p>
        <p>In the kitchen hung a list in her aunt's writing:</p><ul><li>Wind the clock in the hall, never the one upstairs.</li><li>Leave the blue cup where it is.</li><li>If the bell rings at low tide, do not answer.</li></ul>
        <blockquote><p>Whoever keeps a light keeps it for people they will never meet.</p></blockquote>
        \(more(7))
        <table><tr><th>Tide</th><th>Bell</th><th>Light</th></tr><tr><td>High</td><td>silent</td><td>out</td></tr><tr><td>Low</td><td>three strokes, sometimes four</td><td>a glow under the door</td></tr></table>
        \(more(6))<p>More about lamps stands at <a href="https://example.org/lamps">example.org/lamps</a>.</p>
        """
        let rest = ["The Twelfth Door", "Low Tide", "The Keeper’s Book", "Four Hundred and Twelve"].map { Chapter($0, more(16)) }
        return epub(title: "The Lamp at Orrin Head", chapters: [Chapter("The Morning Ferry", one), Chapter("Eleven Rooms", two)] + rest,
                    meta: "<meta property=\"belongs-to-collection\" id=\"s\">The Orrin Tales</meta><meta refines=\"#s\" property=\"group-position\">1</meta>", cover: picture(5, 600, 900, words: "The Lamp at Orrin Head"), more: [("OEBPS/images/hills.png", picture(11, 900, 520))], items: "<item id=\"hills\" href=\"images/hills.png\" media-type=\"image/png\"/>")
    }
    public static func simple(_ n: Int, title: String, author: String, chapters: Int = 6, paragraphs: Int = 12, hasCover: Bool = true, extra: String = "") -> Data {
        var d = Dice(n + 100)
        return epub(title: title, author: author, chapters: (1...max(1, chapters)).map { c in Chapter("Chapter \(c)", (0..<paragraphs).map { _ in "<p>\(paragraph(&d, 3 + d.roll(5)))</p>" }.joined() + (c == 1 ? extra : "")) }, isOld: n % 2 == 0, cover: hasCover ? picture(n, 600, 900, words: title) : nil)
    }
    /// Lines from top to bottom, pages from right to left. The sentences were made up for this test.
    public static func vertical() -> Data {
        let s = "朝の港には、だれもいなかった。灯台の番人は古い時計を直しながら、遠い船の音を聞いていた。「今日は風が弱い」と彼は言った。", t = "机の上には青い茶碗と、まだ開けていない手紙が一通あった。"
        return epub(title: "港の灯", author: "架空 太郎", chapters: [Chapter("朝", (0..<14).map { "<p>\($0 % 2 == 0 ? s : t + s)</p>" }.joined()), Chapter("夜", (0..<12).map { _ in "<p>\(t)\(s)</p>" }.joined())], spine: "page-progression-direction=\"rtl\"", html: "style=\"writing-mode: vertical-rl\"")
    }
    public static func hebrew() -> Data {
        let s = "הסירה יצאה מן הנמל בשעה שש בבוקר, ואיש לא נופף לה לשלום. על השולחן עמד ספל כחול ולידו מכתב (Letter 12) שעוד לא נפתח."
        return epub(title: "המנורה", author: "דמות בדויה", chapters: [Chapter("הבוקר", (0..<16).map { _ in "<p>\(s)</p>" }.joined())], spine: "page-progression-direction=\"rtl\"", html: "dir=\"rtl\"")
    }
    /// About this many bytes of text in chapters, or in one stretch.
    public static func long(_ bytes: Int, hasChapters: Bool = true) -> Data {
        var d = Dice(9), out = "", n = 0
        while out.utf8.count < bytes { if hasChapters, n % 60 == 0 { out += "Chapter \(n / 60 + 1)\n\n" }; out += paragraph(&d, 8) + (hasChapters ? "\n\n" : " "); n += 1 }
        return Data(out.utf8)
    }
}
#endif
