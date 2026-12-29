import Foundation

public enum Colour: Int, Codable, CaseIterable, Sendable {
    case yellow, green, blue, pink, violet
    public var name: String { ["Yellow", "Green", "Blue", "Pink", "Violet"][rawValue] }
}

/// A highlight, with or without a note, or a bookmark. Everything needed to find it again.
public struct Mark: Codable, Hashable, Identifiable, Sendable {
    public var id: Int64 = 0
    public var book: Int64 = 0
    /// Nil for a bookmark.
    public var colour: Colour?
    public var part: Int, start: Int, end: Int
    /// The words themselves, and some before and after.
    public var words: String, before: String, after: String
    /// Fingerprint of the text of its part when it was made.
    public var print: String
    public var note = "", chapter = ""
    public var made: Date = .now, changed: Date = .now
    /// Only for the window: false when its place cannot be found in the book.
    public var isFound = true
    enum CodingKeys: CodingKey { case id, book, colour, part, start, end, words, before, after, print, note, chapter, made, changed }

    public var isBookmark: Bool { colour == nil }
    public var place: Place { Place(part, start) }

    static let around = 40
    /// Takes down the words from `a` to `b`; for a bookmark the words that follow.
    public init(_ p: Part, _ a: Int, _ b: Int, colour: Colour?) {
        let x = min(max(0, a), p.text.length), y = min(max(x, b), p.text.length)
        self.colour = colour
        (part, start, end, self.print) = (p.number, x, colour == nil ? x : y, p.print)
        words = colour == nil ? p.words(x, x + 80) : p.words(x, y)
        before = p.words(x - Self.around, x)
        let z = colour == nil ? x + 80 : y
        after = p.words(z, z + Self.around)
    }
}

/// Finds places again when a book is read in a new way. Never guesses: no place is better than a wrong one.
public enum Anchor {
    /// Is the mark still exactly where it says?
    public static func isExact(_ m: Mark, _ p: Part) -> Bool {
        m.print == p.print && m.start >= 0 && m.end >= m.start && m.end <= p.text.length && (m.isBookmark ? p.words(m.start, m.start + 80) == m.words : p.words(m.start, m.end) == m.words)
    }
    /// The mark at its place in this form of the book, or with `isFound` false.
    public static func find(_ m: Mark, in f: Form) -> Mark {
        var out = m
        out.isFound = true
        if let p = try? f.part(m.part), isExact(m, p) { return out }
        out.isFound = false
        // An empty place, such as a page of a PDF without text: only its own page can be meant
        guard !m.words.isEmpty else {
            if m.isBookmark, f.head.isFixed, let p = try? f.part(m.part), p.text.length == 0 { (out.start, out.end, out.print, out.isFound) = (0, 0, p.print, true) }
            return out
        }
        var best: (score: Int, part: Int, at: Int, print: String, isWhole: Bool)?, second = -1, hits = 0
        let want = m.words as NSString, room = m.before.utf16.count + m.after.utf16.count
        for n in f.head.parts.indices {
            guard let p = try? f.part(n) else { continue }
            var from = 0
            while hits < 5_000 {
                let r = p.text.range(of: m.words, options: .literal, range: NSRange(location: from, length: p.text.length - from))
                guard r.location != NSNotFound else { break }
                hits += 1
                let s = common(m.before, p.words(r.location - Mark.around, r.location), fromEnd: true) + common(m.after, p.words(r.location + r.length, r.location + r.length + Mark.around), fromEnd: false)
                if s > best?.score ?? -1 { second = best?.score ?? -1; best = (s, n, r.location, p.print, n == m.part && p.text.length == want.length + room && s == room) } else { second = max(second, s) }
                from = r.location + 1
            }
        }
        // The words alone are not enough, however few places they have: the same phrase may stand somewhere else while its own place now reads differently
        guard let b = best, hits < 5_000 else { return out }
        // With little or nothing around it, only the very same short part at its old number will do
        let isSure = hits == 1 ? want.length >= 200 || b.score >= 12 || b.isWhole : b.score >= max(12, min(room, 16)) && b.score >= second + 8
        guard isSure else { return out }
        (out.part, out.start, out.end, out.print, out.isFound) = (b.part, b.at, m.isBookmark ? b.at : b.at + want.length, b.print, true)
        return out
    }
    private static func common(_ a: String, _ b: String, fromEnd: Bool) -> Int {
        let x = Array(a.utf16), y = Array(b.utf16)
        var n = 0
        while n < min(x.count, y.count), fromEnd ? x[x.count - 1 - n] == y[y.count - 1 - n] : x[n] == y[n] { n += 1 }
        return n
    }
}
