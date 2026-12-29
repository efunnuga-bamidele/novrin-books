import AppKit
import CoreGraphics
import ImageIO
import PDFKit

/// A picture as bare dots, or a page of a PDF with its letters. What the helper gives back.
public struct Drawing: @unchecked Sendable {
    public struct Spot: Codable, Sendable { public var x: Double, y: Double, w: Double, h: Double, to: Place? = nil, web: String? = nil }
    struct Head: Codable { var width: Int, height: Int, boxes: [Float]?, spots: [Spot]? }
    public let image: CGImage
    /// Left, top, width and height of each letter, in parts of the page. As many as the text has units.
    public let boxes: [CGRect]
    public let spots: [Spot]

    static let side = 6_000
    init?(wire d: Data) {
        guard d.count >= 4 else { return nil }
        let n = (0..<4).reduce(0) { $0 | Int(d[d.startIndex + $1]) << (8 * $1) }
        guard n <= d.count - 4, let h = try? JSONDecoder().decode(Head.self, from: d.subdata(in: d.startIndex + 4..<d.startIndex + 4 + n)), (1...Self.side).contains(h.width), (1...Self.side).contains(h.height) else { return nil }
        let dots = d.subdata(in: d.startIndex + 4 + n..<d.endIndex)
        guard dots.count == h.width * h.height * 4, let p = CGDataProvider(data: dots as CFData),
              let i = CGImage(width: h.width, height: h.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: h.width * 4, space: Self.space, bitmapInfo: Self.info, provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        image = i
        let b = h.boxes ?? []
        guard b.count % 4 == 0, b.allSatisfy({ $0.isFinite && abs($0) < 100 }) else { return nil }
        boxes = stride(from: 0, to: b.count, by: 4).map { CGRect(x: Double(b[$0]), y: Double(b[$0 + 1]), width: Double(max(0, b[$0 + 2])), height: Double(max(0, b[$0 + 3]))) }
        spots = (h.spots ?? []).filter { [$0.x, $0.y, $0.w, $0.h].allSatisfy { $0.isFinite && abs($0) < 100 } && ($0.web.map { Builder.web($0) != nil } ?? true) }
    }
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

    /// Draws into dots, in the helper.
    static func make(_ w: Int, _ h: Int, boxes: [Float]? = nil, spots: [Spot]? = nil, _ draw: (CGContext) -> Void) throws(Trouble) -> Data {
        guard (1...side).contains(w), (1...side).contains(h), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info.rawValue) else { throw Trouble("The picture is too large.") }
        c.interpolationQuality = .high
        draw(c)
        guard let p = c.data, let j = try? JSONEncoder().encode(Head(width: w, height: h, boxes: boxes, spots: spots)) else { throw .damaged }
        var out = Data()
        for k in 0..<4 { out.append(UInt8(truncatingIfNeeded: j.count >> (8 * k))) }
        return out + j + Data(bytes: p, count: w * h * 4)
    }
}

/// Pictures in books. Runs in the helper.
enum Pictures {
    private static func isDrawing(_ d: Data) -> Bool { let s = String(decoding: d.prefix(1_000), as: UTF8.self); return s.contains("<svg") || (s.hasPrefix("<?xml") && !s.contains("<html")) }
    static func size(_ d: Data) -> (Int, Int)? {
        if isDrawing(d) {
            // Only the numbers it gives itself; drawing it comes later
            guard d.count < 8 << 20 else { return nil }
            var m = Markup(String(decoding: d, as: UTF8.self), isXML: true)
            while let t = m.next() {
                guard case .open("svg", let a, _) = t else { continue }
                let v = (a["viewbox"] ?? "").split { $0 == " " || $0 == "," }.compactMap { Double($0) }
                func n(_ s: String?) -> Double? { s.flatMap { $0.hasSuffix("%") ? nil : Declared.length($0, of: 1).map { $0 * 16 } ?? Double($0) } }
                let w = n(a["width"]) ?? (v.count == 4 ? v[2] : 300), h = n(a["height"]) ?? (v.count == 4 ? v[3] : 200)
                guard w >= 1, h >= 1, w < 20_000, h < 20_000 else { return nil }
                return (Int(w), Int(h))
            }
            return nil
        }
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) > 0, let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0, w <= 60_000, h <= 60_000, w * h <= Limits.dots else { return nil }
        return (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? (h, w) : (w, h)
    }
    private static func image(_ d: Data, _ side: Int) throws(Trouble) -> CGImage {
        guard let z = size(d) else { throw Trouble("The picture cannot be read, or it is too large.") }
        if isDrawing(d) {
            let k = min(4, Double(side) / Double(max(z.0, z.1))), w = max(1, Int(Double(z.0) * k)), h = max(1, Int(Double(z.1) * k))
            guard let i = NSImage(data: d), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw .damaged }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            i.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
            NSGraphicsContext.current = nil
            guard let out = c.makeImage() else { throw .damaged }
            return out
        }
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { throw Trouble("The picture is damaged.") }
        return i
    }
    static func dots(_ d: Data, side: Int) throws(Trouble) -> Data {
        let i = try image(d, min(Drawing.side, max(16, side)))
        return try Drawing.make(i.width, i.height) { $0.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)) }
    }
    static func jpeg(_ i: CGImage) -> Data? {
        // On white: a cover may be clear in places
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        c.setFillColor(.white); c.fill(r); c.draw(i, in: r)
        let out = NSMutableData()
        guard let o = c.makeImage(), let to = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, o, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }
    static func cover(_ d: Data) -> Data? { (try? image(d, 700)).flatMap(jpeg) }
}

/// PDF. Runs in the helper.
enum Sheets {
    static func open(_ d: Data) throws(Trouble) -> PDFDocument {
        guard let p = PDFDocument(data: d) else { throw .damaged }
        guard !p.isLocked else { throw Trouble("This PDF needs a password. Novrin Books does not open such books.") }
        guard p.pageCount > 0 else { throw Trouble("The PDF has no pages.") }
        guard p.pageCount <= Limits.pages else { throw Trouble("The PDF has more than 20,000 pages. That is more than Novrin Books opens.") }
        return p
    }
    /// One unit of our text: which unit of the page's own text it comes from, and which share of its box it has. Joined letters such as ﬃ are written out, so that they are found and copied as letters.
    struct Sign { var unit: UInt16, from: Int, share = 0, of = 1 }
    private static let joined: [UInt16: String] = [0xFB00: "ff", 0xFB01: "fi", 0xFB02: "fl", 0xFB03: "ffi", 0xFB04: "ffl", 0xFB05: "st", 0xFB06: "st"]
    static func signs(_ p: PDFPage) -> [Sign] {
        var out: [Sign] = []
        for (k, c) in (p.string ?? "").utf16.prefix(30_000).enumerated() {
            if let j = joined[c]?.utf16 { for (n, x) in j.enumerated() { out.append(Sign(unit: x, from: k, share: n, of: j.count)) } } else { out.append(Sign(unit: c == 10 || c == 13 || c == 0x2029 ? 10 : c < 32 || c == 0xFFFC ? 32 : c, from: k)) }
        }
        return out
    }
    static func text(_ p: PDFPage) -> String { String(decoding: signs(p).map(\.unit), as: UTF16.self) }
    static func read(_ d: Data) throws(Trouble) -> (Head, [PartData], Data?) {
        let p = try open(d)
        var h = Head(kind: .pdf), parts: [PartData] = [], letters = 0
        h.isFixed = true
        h.mayCopy = p.allowsCopying
        let a = p.documentAttributes ?? [:]
        h.title = (a[PDFDocumentAttribute.titleAttribute] as? String)?.tidy() ?? ""
        h.authors = (a[PDFDocumentAttribute.authorAttribute] as? String).map { [$0.tidy(200)] }?.filter { !$0.isEmpty } ?? []
        for n in 0..<p.pageCount {
            autoreleasepool {
                var x = PartData()
                x.text = p.page(at: n).map(text) ?? ""
                let c = x.text.utf16.count
                if c > 0 { x.blocks = [Block(a: 0, b: c)] }
                letters += c
                parts.append(x)
            }
            guard letters <= Limits.letters else { throw Trouble("The book has more text than Novrin Books opens (30 million letters).") }
        }
        // Its own outline; goes no deeper and no longer than a list can show
        var todo = p.outlineRoot.map { [($0, -1)] } ?? [], steps = 0
        while let (o, depth) = todo.popLast(), steps < 20_000 {
            steps += 1
            if depth >= 0, let t = o.label?.tidy(200), !t.isEmpty, let g = o.destination?.page ?? (o.action as? PDFActionGoTo)?.destination.page {
                let n = p.index(for: g)
                if n != NSNotFound, parts.indices.contains(n) { h.contents.append(Entry(title: t, depth: depth, place: Place(n, 0))) }
            }
            if depth < 8 { for k in (0..<min(o.numberOfChildren, 5_000)).reversed() { if let c = o.child(at: k) { todo.append((c, depth + 1)) } } }
        }
        let cover = p.page(at: 0).flatMap { g -> Data? in
            let r = turned(g), k = 700 / max(r.width, r.height, 1)
            return draw(g, Int(r.width * k), Int(r.height * k)).flatMap(Pictures.jpeg)
        }
        return (h, parts, cover)
    }
    /// The page as it is seen, with its turn.
    private static func turned(_ p: PDFPage) -> CGSize {
        let b = p.bounds(for: .cropBox), isSide = p.rotation % 180 != 0
        let w = min(20_000, max(1, b.width)), h = min(20_000, max(1, b.height))
        return isSide ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }
    private static func paint(_ p: PDFPage, _ c: CGContext, _ w: Int, _ h: Int) {
        let r = turned(p)
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.scaleBy(x: Double(w) / r.width, y: Double(h) / r.height)
        p.draw(with: .cropBox, to: c)
    }
    private static func draw(_ p: PDFPage, _ w: Int, _ h: Int) -> CGImage? {
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        paint(p, c, w, h)
        return c.makeImage()
    }
    static func page(_ d: PDFDocument, _ n: Int, width: Int) throws(Trouble) -> Data {
        guard let p = d.page(at: n) else { throw Trouble("There is no such page.") }
        let r = turned(p), box = p.bounds(for: .cropBox), t = p.transform(for: .cropBox)
        var w = Double(min(Drawing.side, max(50, width))), h = w * r.height / r.width
        if h > Double(Drawing.side) { w *= Double(Drawing.side) / h; h = Double(Drawing.side) }
        // From the page's own numbers to parts of the page as it is seen, from the top
        func seen(_ q: CGRect) -> CGRect {
            let z = q.applying(t)
            return CGRect(x: z.minX / r.width, y: 1 - z.maxY / r.height, width: z.width / r.width, height: z.height / r.height)
        }
        _ = box
        let s = signs(p)
        var boxes: [Float] = []
        boxes.reserveCapacity(s.count * 4)
        for k in s {
            // Asked by selection: `characterBounds` counts letters in another way than the text, without line ends
            var q = k.unit == 10 ? .zero : p.selection(for: NSRange(location: k.from, length: 1))?.bounds(for: p) ?? .zero
            if !q.minX.isFinite || !q.minY.isFinite || q.isEmpty { q = .zero } else {
                if k.of > 1 { q = CGRect(x: q.minX + q.width * Double(k.share) / Double(k.of), y: q.minY, width: q.width / Double(k.of), height: q.height) }
                q = seen(q)
            }
            for x in [q.minX, q.minY, q.width, q.height] { boxes.append(x.isFinite && abs(x) < 50 ? (Float(x) * 100_000).rounded() / 100_000 : 0) }
        }
        var spots: [Drawing.Spot] = []
        for a in p.annotations.prefix(5_000) where a.type == "Link" {
            let q = seen(a.bounds)
            var o = Drawing.Spot(x: q.minX, y: q.minY, w: q.width, h: q.height)
            if let u = a.url?.absoluteString ?? (a.action as? PDFActionURL)?.url?.absoluteString { guard Builder.web(u) != nil else { continue }; o.web = u } else if let g = a.destination?.page ?? (a.action as? PDFActionGoTo)?.destination.page {
                let i = d.index(for: g)
                guard i != NSNotFound else { continue }
                o.to = Place(i, 0)
            } else { continue }
            if [o.x, o.y, o.w, o.h].allSatisfy(\.isFinite) { spots.append(o) }
        }
        let wide = max(1, Int(w)), high = max(1, Int(h))
        return try Drawing.make(wide, high, boxes: boxes, spots: spots) { paint(p, $0, wide, high) }
    }
}
