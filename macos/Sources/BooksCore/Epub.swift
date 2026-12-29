import Foundation

/// EPUB 2 and 3.
enum Epub {
    /// Paths inside the container, solved as addresses are. Only ever keys.
    static func path(_ href: String, from file: String) -> String {
        var h = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        h = h.removingPercentEncoding ?? h
        if h.isEmpty { return file }
        var out = h.hasPrefix("/") ? [] : file.split(separator: "/").dropLast().map(String.init)
        for p in h.split(separator: "/") { if p == ".." { if !out.isEmpty { out.removeLast() } } else if p != "." { out.append(String(p)) } }
        return out.joined(separator: "/")
    }
    private static func isOutside(_ h: String) -> Bool { h.hasPrefix("//") || h.range(of: "^[A-Za-z][A-Za-z0-9+.\\-]*:", options: .regularExpression) != nil }
    private static let fonts: Set<String> = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]

    static func protection(_ zip: Zip, pages: Set<String>) throws(Trouble) {
        let list = try zip.read("META-INF/encryption.xml", most: 8 << 20).map { d throws(Trouble) in Node.read(try Letters.read(d, isMarkup: true)) }
        func stop(_ who: String) -> Trouble { Trouble("This book has copy protection\(who). Novrin Books does not open such books.") }
        if zip.find("META-INF/sinf.xml") != nil { throw stop(" by Apple") }
        for e in list?.deep("encrypteddata") ?? [] {
            let way = e.first("encryptionmethod")?["algorithm"] ?? "", what = e.deep("cipherreference").first?["uri"].map { path($0, from: "") } ?? ""
            if !fonts.contains(way) || pages.contains(what) {
                if zip.find("META-INF/license.lcpl") != nil || zip.find("license.lcpl") != nil { throw stop(" by Readium LCP") }
                throw stop(zip.find("META-INF/rights.xml") != nil ? " by Adobe" : "")
            }
        }
        if zip.find("META-INF/license.lcpl") != nil { throw stop(" by Readium LCP") }
    }

    /// `size` measures a picture without drawing it.
    static func read(_ data: Data, size: @escaping (Data) -> (Int, Int)?, cover small: (Data) -> Data?) throws(Trouble) -> (Head, [PartData], Data?) {
        let zip = try Zip(data)
        var room = Limits.text
        func text(_ name: String) throws(Trouble) -> String? {
            guard let d = try zip.read(name, most: room) else { return nil }
            room -= d.count
            return try Letters.read(d, isMarkup: true)
        }
        guard let box = try text("META-INF/container.xml") else { throw Trouble("This is a ZIP file, but not an EPUB book.") }
        guard let root = Node.read(box).deep("rootfile").compactMap({ $0["full-path"] }).map({ path($0, from: "") }).first(where: { zip.find($0) != nil }), let list = try text(root) else { throw Trouble("The book has no list of its contents.") }
        let opf = Node.read(list), meta = opf.deep("metadata").first
        struct Item { let path: String, type: String, properties: String }
        var items: [String: Item] = [:]
        for i in opf.deep("item") { if let id = i["id"], let h = i["href"], !isOutside(h), items[id] == nil { items[id] = Item(path: path(h, from: root), type: i["media-type"]?.lowercased() ?? "", properties: i["properties"] ?? "") } }
        let spine = opf.deep("spine").first
        var pages: [String] = [], seen = Set<String>()
        for r in spine?.all("itemref") ?? [] { if let i = r["idref"].flatMap({ items[$0] }), let p = zip.find(i.path), seen.insert(p).inserted { pages.append(p) } }
        try protection(zip, pages: seen)
        guard !pages.isEmpty else { throw Trouble("The book has no pages.") }

        var h = Head(kind: .epub)
        h.title = meta?.deep("title").first?.whole.tidy() ?? ""
        h.authors = Array((meta?.deep("creator") ?? []).filter { ($0["role"] ?? "aut") == "aut" }.map { $0.whole.tidy(120) }.filter { !$0.isEmpty }.prefix(20))
        h.language = meta?.deep("language").first?.whole.tidy(20)
        h.publisher = meta?.deep("publisher").first?.whole.tidy(120)
        h.year = meta?.deep("date").first?.whole.range(of: "[0-9]{4}", options: .regularExpression).flatMap { r in meta?.deep("date").first.map { String($0.whole[r]) } }
        let metas = meta?.deep("meta") ?? []
        func named(_ n: String) -> String? { metas.first { $0["name"] == n }?["content"] }
        if let s = metas.first(where: { $0["property"] == "belongs-to-collection" }) {
            h.series = s.whole.tidy(200)
            h.number = metas.first { $0["property"] == "group-position" && ($0["refines"] == "#" + (s["id"] ?? "") || $0["refines"] == nil) }.flatMap { Double($0.whole.trimmingCharacters(in: .whitespacesAndNewlines)) }
        } else if let s = named("calibre:series") { h.series = s.tidy(200); h.number = named("calibre:series_index").flatMap(Double.init) }
        if h.series?.isEmpty == true { h.series = nil }
        if let n = h.number, !n.isFinite || abs(n) > 100_000 { h.number = nil }

        let b = Builder()
        var styles = Limits.styles, sheets: [String: String] = [:], sizes: [String: (Int, Int)?] = [:], broken = 0, pictureRoom = 2_000 << 20
        for p in pages {
            do throws(Trouble) {
                guard let t = try text(p) else { continue }
                // Its style sheets, each read only once
                b.sheet = Sheet()
                for n in Node.links(t).prefix(20) {
                    let s = path(n, from: p)
                    if sheets[s] == nil { if let d = try? zip.read(s, most: styles) { styles -= d.count; sheets[s] = (try? Letters.read(d, isMarkup: true)) ?? "" } else { sheets[s] = "" } }
                    b.sheet.add(sheets[s] ?? "")
                }
                for s in Node.styles(t) where s.utf8.count <= styles { b.sheet.add(s) }
                b.picture = { src in
                    guard !src.isEmpty, !isOutside(src), let n = zip.find(path(src, from: p)) else { return nil }
                    if sizes[n] == nil { sizes[n] = .some((try? zip.read(n, most: min(Limits.picture, pictureRoom))).flatMap { d in pictureRoom -= d.count; return size(d) }) }
                    return sizes[n].flatMap { $0 }.map { (n, $0.0, $0.1) }
                }
                b.begin(p)
                try b.read(t, isXML: true)
                try b.end()
            } catch {
                // What is too much for the whole book ends it; one bad page does not
                if error == Zip.tooLarge || b.letters > Limits.letters || b.marks > Limits.marks { throw error }
                broken += 1
                try b.end()
            }
        }
        if broken == pages.count { throw .damaged }
        if broken > 0 { h.notices.append("\(broken) of \(pages.count) pages of the book are damaged and were left out.") }
        guard b.letters > 0 else { throw Trouble("There is no text and no picture in the book.") }

        // Contents: the list of EPUB 3, that of EPUB 2, or the headings
        var entries: [(String, Int, String)] = []
        if let n = items.values.first(where: { $0.properties.split(separator: " ").contains("nav") })?.path, let t = try? text(n) {
            let all = Node.read(t).deep("nav")
            if let nav = all.first(where: { ($0["type"] ?? "").contains("toc") }) ?? all.first { outline(nav, 0, n, &entries) }
        }
        if entries.isEmpty, let n = spine?["toc"].flatMap({ items[$0]?.path }) ?? items.values.first(where: { $0.type == "application/x-dtbncx+xml" })?.path, let t = try? text(n) { for m in Node.read(t).deep("navmap").prefix(1) { points(m, 0, n, &entries) } }
        func anchor(_ href: String, _ from: String) -> String? {
            guard !isOutside(href) else { return nil }
            let f = path(href, from: from), file = zip.find(f) ?? f
            if let i = href.firstIndex(of: "#") { let id = String(href[href.index(after: i)...]), k = file + "#" + (id.removingPercentEncoding ?? id); if b.anchors[k] != nil { return k } }
            return b.anchors[file] != nil ? file : nil
        }
        // Which file each part came from
        let files = b.files
        b.finish { n, href in anchor(href, files[safe: n]) }
        h.contents = Array(entries.compactMap { t, d, f in b.anchors[f].map { Entry(title: t, depth: min(d, 8), place: b.real($0.place)) } }.prefix(20_000))
        if h.contents.isEmpty { h.contents = b.headings.map { Entry(title: $0.title, depth: $0.depth, place: b.real($0.place)) } }
        func outline(_ n: Node, _ depth: Int, _ file: String, _ out: inout [(String, Int, String)]) {
            for l in n.children where l.name == "ol" { for i in l.all("li") {
                if let a = i.first("a") ?? i.first("span") { let t = a.whole.tidy(200); if !t.isEmpty, let k = anchor(a["href"] ?? i.deep("a").first?["href"] ?? "", file) { out.append((t, depth, k)) } }
                outline(i, depth + 1, file, &out)
            } }
        }
        func points(_ n: Node, _ depth: Int, _ file: String, _ out: inout [(String, Int, String)]) {
            for p in n.all("navpoint") {
                let t = p.first("navlabel")?.whole.tidy(200) ?? ""
                if !t.isEmpty, let k = anchor(p.first("content")?["src"] ?? "", file) { out.append((t, depth, k)) }
                points(p, depth + 1, file, &out)
            }
        }

        h.isRTL = spine?["page-progression-direction"] == "rtl" || b.isRTL
        h.isVertical = b.isVertical
        if b.isVertical { h.isRTL = true }
        if h.title.isEmpty { h.title = b.title.tidy() }

        // The cover: named as such, or the first picture of the first page
        let named2 = items.values.first { $0.properties.split(separator: " ").contains("cover-image") }?.path ?? named("cover").flatMap { items[$0] }.flatMap { $0.type.hasPrefix("image/") ? $0.path : nil }
        let first = b.parts.first.flatMap { p in p.text.utf16.count < 400 ? p.pictures.first?.name : nil }
        var cover: Data?
        for n in [named2, first].compactMap({ $0 }) where cover == nil { cover = (try? zip.read(n, most: Limits.picture)).flatMap { small($0) } }
        return (h, b.parts, cover)
    }
}
extension Node {
    /// The addresses of the style sheets a page asks for.
    static func links(_ t: String) -> [String] { heads(t).0 }
    static func styles(_ t: String) -> [String] { heads(t).1 }
    private static func heads(_ t: String) -> ([String], [String]) {
        var m = Markup(t, isXML: true), a: [String] = [], b: [String] = [], isStyle = false, count = 0
        while let x = m.next(), count < 2_000 {
            count += 1
            switch x {
            case .open("link", let q, _): if (q["rel"] ?? "").lowercased() == "stylesheet", let h = q["href"] { a.append(h) }
            case .open("style", _, let e): isStyle = !e
            case .open("body", _, _): return (a, b)
            case .text(let s): if isStyle { b.append(s) }
            case .close("style"): isStyle = false
            default: break
            }
        }
        return (a, b)
    }
}
extension Array where Element == String {
    subscript(safe n: Int) -> String { indices.contains(n) ? self[n] : "" }
}
