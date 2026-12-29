import Foundation

/// How a stretch of text looks.
public struct Ink: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let bold = Ink(rawValue: 1), italic = Ink(rawValue: 2), mono = Ink(rawValue: 4), small = Ink(rawValue: 8), raised = Ink(rawValue: 16), lowered = Ink(rawValue: 32), under = Ink(rawValue: 64), strike = Ink(rawValue: 128), caps = Ink(rawValue: 256)
}
public struct Span: Codable, Hashable, Sendable { public var a: Int, b: Int, ink: Ink }
public struct Link: Codable, Hashable, Sendable {
    public var a: Int, b: Int
    /// Inside the book. `end` is where the note it leads to ends.
    public var to: Place?, end: Int?, isNote: Bool?
    public var web: String?
    /// A place on a sheet has no letters.
    public init(to: Place?, web: String?) { (a, b, self.to, self.web) = (0, 0, to, web) }
    init(a: Int, b: Int, to: Place? = nil, end: Int? = nil, isNote: Bool? = nil, web: String? = nil) { (self.a, self.b, self.to, self.end, self.isNote, self.web) = (a, b, to, end, isNote, web) }
}
public struct Picture: Codable, Hashable, Sendable { public var at: Int, name: String, width: Int, height: Int, alt: String }
/// A paragraph. Lengths are in the size of the letters.
public struct Block: Codable, Hashable, Sendable {
    public enum Align: Int, Codable, Sendable { case natural, center, left, right }
    /// A field of a table: blocks with the same row stand beside each other.
    public struct Cell: Codable, Hashable, Sendable { public var row: Int, column: Int, columns: Int, wide: Int }
    public var a: Int, b: Int
    /// 1 to 6 for headings.
    public var heading: Int?
    public var align: Align?
    public var first: Double?, left: Double?, right: Double?, before: Double?, after: Double?
    public var marker: String?
    public var isPre: Bool?, isRTL: Bool?, breaks: Bool?
    /// Goes on from the paragraph before, which was too long.
    public var goesOn: Bool?
    public var cell: Cell?
}
public struct PartData: Codable, Sendable {
    public var title: String?
    public var text = "", blocks: [Block] = [], spans: [Span] = [], links: [Link] = [], pictures: [Picture] = []
}
public enum BookKind: String, Codable, Sendable, CaseIterable {
    case epub, pdf, html, markdown, text
    public var name: String { switch self { case .epub: "EPUB"; case .pdf: "PDF"; case .html: "HTML"; case .markdown: "Markdown"; case .text: "Text" } }
}
public struct Entry: Codable, Hashable, Sendable {
    public var title: String, depth: Int, place: Place
    public init(title: String, depth: Int, place: Place) { (self.title, self.depth, self.place) = (title, depth, place) }
}
public struct Head: Codable, Sendable {
    public struct Info: Codable, Sendable { public var length: Int; var from: Int, size: Int; public var print: String }
    var version = Form.version
    public var kind: BookKind
    public var title = "", authors: [String] = [], language: String?, series: String?, number: Double?, publisher: String?, year: String?
    /// The book is turned from right to left; its lines stand from top to bottom; its pages have a fixed look; its text may be copied.
    public var isRTL = false, isVertical = false, isFixed = false, mayCopy = true
    public var contents: [Entry] = [], parts: [Info] = []
    var coverFrom = 0, coverSize = 0
    /// What was left out, for the user.
    public var notices: [String] = []
}

/// A book as the window sees it: text, and what is where in it. Made by the helper, so nothing in it is believed without a check.
public final class Form: @unchecked Sendable {
    /// Goes up when books are read differently; then forms are made again, and places are looked for by their words.
    public static let version = 1
    private static let mark = Data("NBF1".utf8)
    public let head: Head
    private let data: Data, body: Int
    private let turn = NSLock()
    private var kept: [Int: Part] = [:], order: [Int] = []
    /// Letters before each part; the last is the whole book.
    public let starts: [Int]

    public init(_ d: Data) throws(Trouble) {
        let bad = Trouble("The reading form of the book is damaged.")
        guard d.count >= 8, d.startIndex == 0, d.prefix(4) == Self.mark else { throw bad }
        let n = (0..<4).reduce(0) { $0 | Int(d[4 + $1]) << (8 * $1) }
        guard n <= d.count - 8, let h = try? JSONDecoder().decode(Head.self, from: d[8..<8 + n]) else { throw bad }
        (data, body, head) = (d, 8 + n, h)
        let room = d.count - body
        guard h.version == Self.version, !h.parts.isEmpty, h.parts.count <= 200_000, h.coverFrom >= 0, h.coverSize >= 0, h.coverSize <= room, h.coverFrom <= room - h.coverSize,
              h.parts.allSatisfy({ $0.from >= 0 && $0.size >= 0 && $0.size <= room && $0.from <= room - $0.size && $0.length >= 0 && $0.length <= Limits.letters && $0.print.count <= 64 }),
              h.contents.allSatisfy({ e in h.parts.indices.contains(e.place.part) && (0...h.parts[e.place.part].length).contains(e.place.at) && (0...20).contains(e.depth) }) else { throw bad }
        guard ([h.title, h.language ?? "", h.series ?? "", h.publisher ?? "", h.year ?? ""] + h.authors + h.notices + h.contents.map(\.title)).allSatisfy({ $0.utf8.count <= 8_000 }), h.authors.count <= 1_000, h.number.map({ $0.isFinite && abs($0) < 1_000_000 }) ?? true else { throw bad }
        var s = [0]
        for p in h.parts { s.append(s[s.count - 1] + p.length) }
        guard s[s.count - 1] <= Limits.letters * 2 else { throw bad }
        starts = s
    }
    public var length: Int { starts[starts.count - 1] }
    public func position(_ p: Place) -> Int { starts[min(max(0, p.part), head.parts.count - 1)] + p.at }
    public func place(_ position: Int) -> Place {
        let x = min(max(0, position), length)
        var a = 0, b = head.parts.count - 1
        while a < b { let m = (a + b + 1) / 2; if starts[m] <= x { a = m } else { b = m - 1 } }
        return Place(a, x - starts[a])
    }
    /// Reads every part once, so that a damaged one is noticed before the book is opened.
    func check() throws(Trouble) { for n in head.parts.indices { _ = try part(n) } }
    var cover: Data? { head.coverSize > 0 ? data.subdata(in: body + head.coverFrom..<body + head.coverFrom + head.coverSize) : nil }

    /// The last few parts stay in memory.
    public func part(_ n: Int) throws(Trouble) -> Part {
        if let p = turn.withLock({ kept[n] }) { return p }
        guard head.parts.indices.contains(n) else { throw Trouble("The book has no such part.") }
        let i = head.parts[n]
        guard let d = try? JSONDecoder().decode(PartData.self, from: data.subdata(in: body + i.from..<body + i.from + i.size)) else { throw Trouble("A part of the reading form is damaged.") }
        let p = Part(n, d, print: i.print)
        guard p.text.length == i.length, isSound(p) else { throw Trouble("A part of the reading form is damaged.") }
        turn.withLock { kept[n] = p; order.removeAll { $0 == n }; order.append(n); if order.count > 24 { kept[order.removeFirst()] = nil } }
        return p
    }
    private func isSound(_ p: Part) -> Bool {
        let n = p.text.length, d = p.data
        func ok(_ x: Double?, _ most: Double = 40) -> Bool { x.map { $0.isFinite && abs($0) <= most } ?? true }
        var last = 0
        for b in d.blocks {
            guard b.a >= last, b.b >= b.a, b.b <= n, b.b - b.a <= Limits.paragraph * 4, ok(b.first), ok(b.left), ok(b.right), ok(b.before), ok(b.after), (b.marker?.utf16.count ?? 0) <= 20, (1...6).contains(b.heading ?? 1) else { return false }
            if let c = b.cell { guard c.row >= 0, (1...8).contains(c.columns), (0..<c.columns).contains(c.column), c.wide >= 1, c.column + c.wide <= c.columns else { return false } }
            last = b.b
        }
        func inside(_ a: Int, _ b: Int) -> Bool { a >= 0 && a <= b && b <= n }
        last = 0
        for s in d.spans { guard s.a >= last, inside(s.a, s.b) else { return false }; last = s.b }
        last = 0
        for l in d.links {
            guard l.a >= last, inside(l.a, l.b) else { return false }
            last = l.b
            if let t = l.to { guard head.parts.indices.contains(t.part), (0...head.parts[t.part].length).contains(t.at), (l.end ?? t.at) >= t.at, (l.end ?? 0) <= head.parts[t.part].length else { return false } }
        }
        last = -1
        for x in d.pictures { guard x.at > last, x.at < n, x.width > 0, x.height > 0, x.width <= 100_000, x.height <= 100_000 else { return false }; last = x.at }
        return true
    }

    /// Writes a form. Parts without any text stay, so that numbers fit.
    static func write(_ head: Head, _ parts: [PartData], cover: Data?) throws(Trouble) -> Data {
        var h = head, body = Data()
        let e = JSONEncoder()
        // The same book always gives the same bytes
        e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        h.parts = []
        do {
            for p in parts {
                let d = try e.encode(p)
                h.parts.append(.init(length: p.text.utf16.count, from: body.count, size: d.count, print: Digest.print(p.text)))
                body.append(d)
            }
            if let c = cover { h.coverFrom = body.count; h.coverSize = c.count; body.append(c) }
            let d = try e.encode(h)
            var out = mark
            for k in 0..<4 { out.append(UInt8(truncatingIfNeeded: d.count >> (8 * k))) }
            return out + d + body
        } catch { throw Trouble("The book could not be turned into its reading form.") }
    }
}

/// One part of a book.
public final class Part: @unchecked Sendable {
    public let number: Int, data: PartData, text: NSString, print: String
    init(_ n: Int, _ d: PartData, print: String) {
        (number, data, self.print) = (n, d, print)
        // Real UTF-16 inside, for quick steps to any place
        let u = Array(d.text.utf16)
        text = u.withUnsafeBufferPointer { b in b.baseAddress.map { NSString(characters: $0, length: b.count) } ?? "" }
    }
    /// Words of the text, cut to what is there. Line breaks and pictures become spaces.
    public func words(_ a: Int, _ b: Int) -> String {
        let x = min(max(0, a), text.length), y = min(max(x, b), text.length)
        return text.substring(with: NSRange(location: x, length: y - x))
    }
    /// The text for comparing: every sign at its own number, but one kind of apostrophe, quotation mark, hyphen and gap.
    public var plain: NSString { turn.withLock { if let p = simpler { return p }; let p = made; simpler = p; return p } }
    private let turn = NSLock()
    private var simpler: NSString?
    private var made: NSString {
        var u = Array(data.text.utf16)
        for k in u.indices where u[k] > 0x9F || u[k] == 10 { u[k] = Self.simple(u[k]) }
        return u.withUnsafeBufferPointer { b in b.baseAddress.map { NSString(characters: $0, length: b.count) } ?? "" }
    }
    static func simple(_ c: UInt16) -> UInt16 {
        switch c {
        case 0x2018, 0x2019, 0x201B, 0x02BC, 0x2032: 39
        case 0x201C, 0x201D, 0x201E, 0x201F: 34
        case 0x2010, 0x2011: 45
        case 10, 0xA0, 0x2028, 0x202F, 0x2009, 0x2002, 0x2003: 32
        default: c
        }
    }
    static func simple(_ s: String) -> String { String(decoding: s.utf16.map(simple), as: UTF16.self) }
    public func link(at n: Int) -> Link? { data.links.first { $0.a <= n && n < $0.b } }
    public func picture(at n: Int) -> Picture? { data.pictures.first { $0.at == n } }
}
public extension String {
    /// For reading, quoting and speaking: one line, without the signs that stand for pictures.
    var flat: String { split(whereSeparator: { $0.isWhitespace || $0.isNewline || $0 == "\u{FFFC}" }).joined(separator: " ") }
}
