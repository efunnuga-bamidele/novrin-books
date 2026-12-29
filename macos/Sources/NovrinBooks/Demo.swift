#if DEBUG
import AppKit
import BooksCore
import NovrinKit

/// `NOVRIN_DEMO=1`, a picture or the self-test: invented books in a folder of their own. Nothing real is read.
@MainActor enum Demo {
    private static let e = ProcessInfo.processInfo.environment
    private static let base: URL? = {
        if let own = SelfTest.folder { return own }
        guard e["NOVRIN_DEMO"] != nil || e["NOVRIN_SNAPSHOT"] != nil else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent("novrin-books-demo-\(getpid())", isDirectory: true)
    }()
    static let folder: AppFolder? = base.map { AppFolder(url: $0.appendingPathComponent("data", isDirectory: true)) }
    static var files: URL { base!.appendingPathComponent("Books to add", isDirectory: true) }
    /// Only ever the folder made above.
    static func cleanUp() { if SelfTest.folder == nil, let b = base, b.lastPathComponent.hasPrefix("novrin-books-demo-") { try? FileManager.default.removeItem(at: b) } }
    /// Where a test's Trash is, so that the real one stays out of it.
    static var trash: (any TrashCan)? { base.map { Bin(folder: $0.appendingPathComponent("Trash", isDirectory: true)) } }
    struct Bin: TrashCan {
        let folder: URL
        func put(_ u: URL) throws -> URL? { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); let to = folder.appendingPathComponent(UUID().uuidString.prefix(6) + " " + u.lastPathComponent); try FileManager.default.moveItem(at: u, to: to); return to }
    }
    /// Says nothing, but notes what it would have said.
    final class Silent: Speaker {
        var said: [String] = []
        private var then: (@MainActor () -> Void)?
        func say(_ text: String, voice: String?, language: String, speed: Double, then t: @escaping @MainActor () -> Void) { said.append(text); then = t }
        func stop() { then = nil }
        func finish() { let t = then; then = nil; t?() }
    }
    static let voice = Silent()
    static func prepare(_ m: BooksModel) {
        guard base != nil else { return }
        m.speaker = voice
        m.hand = { u, _ in print("would open \(u.isFileURL ? u.lastPathComponent : u.absoluteString)") }
        makeFiles()
        if SelfTest.folder == nil, e["NOVRIN_SCENES"] != "first" { m.add([files]) }
    }
    static func makeFiles() {
        try! FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        func put(_ n: String, _ d: Data) { try! d.write(to: files.appendingPathComponent(n)) }
        put("The Lamp at Orrin Head.epub", Samples.story())
        let some = [("A Ledger of Small Rivers", "Joran Hale"), ("Salt and Copper", "Nadia Firth"), ("The Patient Clock", "Mira Oldwater"), ("Winter Maps", "Elias Kern"), ("Letters to a Bridge", "Oona Marsh"), ("The Crooked Orchard", "Tomas Reed"), ("Bread for the Night Train", "Ines Calder"), ("Quiet Engines", "Ruben Vale"), ("The Sparrow Cellar", "Mira Oldwater")]
        for (n, b) in some.enumerated() { put("\(b.0).epub", Samples.simple(n + 20, title: b.0, author: b.1, chapters: 5, paragraphs: 14, hasCover: n % 3 != 2)) }
        put("Tide Tables.pdf", Samples.pdf(title: "Tide Tables", pages: 12))
        put("港の灯.epub", Samples.vertical())
        put("המנורה.epub", Samples.hebrew())
        put("Notes on Lamps.md", Data("# Notes on Lamps\n\nBy nobody in particular.\n\n## Oil\n\nAn *old* lamp wants **patience** and a clean wick.\n\n- Trim it.\n- Fill it.\n- Wait.\n\n## Glass\n\nGlass forgets nothing.\n".utf8))
        put("A Long Walk.txt", Samples.long(400_000))
        put("Torn.epub", Data("PK\u{3}\u{4}this is no book".utf8))
        put("Locked.epub", Samples.epub(title: "Locked", chapters: [.init("One", "<p>x</p>")], more: [("META-INF/rights.xml", Data("<rights/>".utf8)), ("META-INF/encryption.xml", Data("<encryption xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" xmlns:enc=\"http://www.w3.org/2001/04/xmlenc#\"><enc:EncryptedData><enc:EncryptionMethod Algorithm=\"http://www.w3.org/2001/04/xmlenc#aes128-cbc\"/><enc:CipherData><enc:CipherReference URI=\"OEBPS/text/c1.xhtml\"/></enc:CipherData></enc:EncryptedData></encryption>".utf8))]))
    }
    static func named(_ m: BooksModel, _ t: String) -> Book? { m.books.first { $0.title.contains(t) } }
    /// As after some weeks of use.
    static func use(_ m: BooksModel) {
        let l = m.keeper.library
        m.act { _ in
            guard let lamp = named(m, "Orrin") else { return }
            let f = try m.keeper.form(lamp)
            func mark(_ w: String, _ c: Colour?, _ note: String = "", _ chapter: String) throws {
                for h in Search.inside(f, w, most: 1) { var k = Mark(try f.part(h.place.part), h.place.at, h.end, colour: c); k.book = lamp.id; k.note = note; k.chapter = chapter; _ = try l.add(k) }
            }
            try mark("The water was the colour of old spoons.", .yellow, "", "The Morning Ferry")
            try mark("began again without any sign of regret", .green, "Like a tide. Compare with the clock in chapter two.", "The Morning Ferry")
            try mark("The light has been out for years", .blue, "", "The Morning Ferry")
            try mark("Whoever keeps a light", .pink, "The heart of the book, I think.", "Eleven Rooms")
            try mark("The house had eleven rooms", nil, "", "Eleven Rooms")
            _ = try l.makeCollection("By the sea", m.books.filter { ["Orrin", "Salt", "Tide", "Ledger"].contains(where: $0.title.contains) }.map(\.id))
            _ = try l.makeCollection("For the winter", m.books.filter { ["Winter", "Clock", "Bread"].contains(where: $0.title.contains) }.map(\.id))
            for (n, b) in m.books.enumerated() {
                var x = b
                if n % 4 == 1 { x.tags = ["novel"] } else if n % 4 == 2 { x.tags = ["novel", "borrowed idea"] }
                if n % 5 == 2 { x.state = .finished; x.finished = .now.addingTimeInterval(-86_400 * 3); x.done = 1 }
                if n % 5 == 3 { x.state = .reading; x.done = Double(n % 7) / 8 + 0.1; x.opened = .now.addingTimeInterval(-3_600 * Double(n)) }
                try l.update(x)
            }
            for (n, s) in [900.0, 0, 1_500, 700, 0, 0, 2_100, 1_200, 300, 1_800, 0, 1_000, 1_400, 840].enumerated() where s > 0 { try l.read(s, of: lamp.id, on: Library.day(.now.addingTimeInterval(-86_400 * Double(13 - n)))) }
            var h = m.habits; h.goal = 20; m.set(habits: h)
        }
    }
}

/// `NOVRIN_SNAPSHOT=folder` writes pictures of the app's own window, one for each scene, and quits. `NOVRIN_SCENES=shelf,page,...`, `NOVRIN_SIZE=1200x760`, `NOVRIN_LOOK=light|dark`.
@MainActor enum Snapshot {
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = ProcessInfo.processInfo.environment
        guard let path = e["NOVRIN_SNAPSHOT"] else { return false }
        Task {
            let m = app.model, w = app.window, look = e["NOVRIN_LOOK"] ?? "dark"
            w.setFrameAutosaveName("")
            let size = (e["NOVRIN_SIZE"] ?? "1240x800").split(separator: "x").compactMap { Double($0) }
            w.setContentSize(NSSize(width: size[0], height: size[1]))
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.orderFrontRegardless()
            @MainActor func wait(_ s: Double, _ check: @MainActor () -> Bool) async { let end = Date.now + s; while Date.now < end, !check() { try? await Task.sleep(for: .milliseconds(40)) } }
            let scenes = (e["NOVRIN_SCENES"] ?? "shelf,filter,select,find,marks,reading,settings,info,tags,remove,refused,page,chosen,mark,note,web,word,contents,notes,search,look,picture,table,scroll,narrow,vertical,hebrew,pdf,plain,small").split(separator: ",").map(String.init)
            if scenes != ["first"] {
                await wait(60) { m.adding == nil && m.books.count > 13 }
                Demo.use(m)
            }
            var plain = m.look
            plain.paper = look == "dark" ? .dark : .light
            @MainActor func open(_ t: String) async { m.open(Demo.named(m, t)!.id); await wait(8) { m.reader != nil && m.opening == nil && (m.reader?.leaves.isEmpty == false) } }
            @MainActor func leaf() -> LeafView? { @MainActor func find(_ v: NSView) -> LeafView? { (v as? LeafView) ?? v.subviews.lazy.compactMap(find).first }; return w.contentView.flatMap(find) }
            @MainActor func words(_ s: String) async { let r = m.reader!; if let h = Search.inside(r.form, s, most: 1).first { r.jump(to: h.place); try? await Task.sleep(for: .milliseconds(300)); let b = leaf()!.boxes(h.place.part, h.place.at, h.end); leaf()!.down(CGPoint(x: b[0].minX + 1, y: b[0].midY), clicks: 1); leaf()!.drag(CGPoint(x: b.last!.maxX - 1, y: b.last!.midY)); leaf()!.up(CGPoint(x: b.last!.maxX - 1, y: b.last!.midY), clicks: 1) } }
            @MainActor func click(_ s: String) async { let r = m.reader!; if let h = Search.inside(r.form, s, most: 1).first { r.jump(to: Place(h.place.part, h.place.at)); try? await Task.sleep(for: .milliseconds(300)); if let b = leaf()!.boxes(h.place.part, h.place.at, h.end).first { let q = CGPoint(x: b.midX, y: b.midY); leaf()!.down(q, clicks: 1); leaf()!.up(q, clicks: 1) } } }
            for scene in scenes {
                if m.reader != nil { m.closeReader() }
                (m.sheet, m.section, m.question, m.selection, m.filter, m.undo, m.messages) = (nil, .shelf, "", [], .all, nil, [])
                m.set(look: plain)
                w.setContentSize(NSSize(width: size[0], height: size[1]))
                await wait(3) { w.attachedSheet == nil }
                switch scene {
                case "shelf", "first": break
                case "filter": m.filter = .collection(m.collections[0].id)
                case "select": m.selection = Set(m.shelf.prefix(3).map(\.id))
                case "find": m.question = "lamp"; await wait(5) { !m.isFinding && !m.found.isEmpty }
                case "marks": m.section = .marks
                case "reading": m.section = .reading
                case "settings": m.section = .settings
                case "info": m.sheet = .info(Demo.named(m, "Orrin")!.id)
                case "tags": m.sheet = .tags(m.shelf.prefix(3).map(\.id))
                case "remove": m.sheet = .remove([Demo.named(m, "Orrin")!.id])
                case "refused": m.sheet = .refused
                case "page": await open("Orrin"); m.reader?.jump(to: m.reader!.form.start, isFirst: true)
                case "chosen": await open("Orrin"); await words("began again without any sign")
                case "mark": await open("Orrin"); await click("any sign of regret")
                case "note": await open("Orrin"); await click("envelope1"); if m.reader?.card == nil, let l = try? m.reader?.form.part(0).data.links.first { m.reader?.follow(l, box: CGRect(x: 400, y: 200, width: 20, height: 20)) }
                case "web": await open("Orrin"); await click("example.org")
                case "word": await open("Orrin"); await words("lighthouse"); m.reader?.lookUp()
                case "contents": await open("Orrin"); m.reader?.panel = .contents
                case "notes": await open("Orrin"); m.reader?.panel = .marks
                case "search": await open("Orrin"); m.reader?.panel = .search; m.reader?.question = "lantern"; await wait(4) { m.reader?.hits.isEmpty == false }
                case "look": await open("Orrin"); m.reader?.showsLook = true
                case "picture": await open("Orrin"); if let p = m.reader!.form.head.parts.indices.lazy.compactMap({ try? m.reader!.form.part($0).data.pictures.first }).last { m.reader?.enlarge(p); await wait(5) { m.reader?.picture(p.name, side: 3_200) != nil } }
                case "table": await open("Orrin"); m.reader?.jump(to: Search.inside(m.reader!.form, "three strokes", most: 1).first!.place)
                case "scroll": var l = plain; l.scrolls = true; l.paper = .sepia; m.set(look: l); await open("Orrin"); m.reader?.jump(to: Place(1, 0))
                case "narrow": var l = plain; l.columns = .one; l.size = 24; l.face = .avenir; l.justifies = true; l.paper = .sepia; m.set(look: l); await open("Clock"); m.reader?.jump(to: Place(1, 0))
                case "vertical": await open("港"); if let p = try? m.reader?.form.part(0) { m.reader?.choose(p.number, 40, 90) }
                case "hebrew": await open("המנורה")
                case "pdf": await open("Tide"); m.reader?.jump(to: Place(2, 0)); await wait(5) { m.reader?.sheets.count ?? 0 > 1 }
                case "plain": await open("Notes on")
                case "small": w.setContentSize(w.contentMinSize)
                default: print("no scene \(scene)")
                }
                try? await Task.sleep(for: .seconds(1))
                write(w.attachedSheet ?? w, to: "\(path)/\(scene)-\(look).png")
                if scene == "look", let p = NSApp.windows.first(where: { $0 !== w && $0.isVisible && $0.className.contains("Popover") }) { write(p, to: "\(path)/lookpanel-\(look).png") }
            }
            m.stop()
            Demo.cleanUp()
            exit(0)
        }
        return true
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
@MainActor enum SelfTest {
    nonisolated static let folder: URL? = nil
    static func runIfAsked(_ app: AppDelegate) -> Bool { false }
}
#endif
