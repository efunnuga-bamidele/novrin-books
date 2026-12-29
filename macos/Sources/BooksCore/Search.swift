import Foundation
import SQLite3

/// A passage that fits a question.
public struct Hit: Hashable, Identifiable, Sendable {
    public let book: Int64, place: Place, end: Int
    /// The line around it, and where the words are in it.
    public let line: String, bold: [Range<Int>]
    public var id: String { "\(book) \(place.part) \(place.at)" }
}
public struct Found: Identifiable, Sendable {
    public let book: Int64, count: Int
    public var hits: [Hit]
    public var id: Int64 { book }
}

/// A question: all words must be there; the last may be the beginning of one; words in quotation marks stand together.
public struct Question: Sendable, Equatable {
    /// For the index.
    let words: [String]
    /// Compared again in the text itself, because the index does not know what stands beside what.
    let exact: [String]
    /// For showing.
    let shown: [String]
    public var isEmpty: Bool { words.isEmpty }

    public init(_ s: String) {
        var w: [String] = [], e: [String] = [], show: [String] = []
        for (n, piece) in Part.simple(String(s.prefix(300))).split(separator: "\"", omittingEmptySubsequences: false).enumerated() {
            let isQuoted = n % 2 == 1, parts = piece.split(whereSeparator: \.isWhitespace).map(String.init)
            if isQuoted { let p = parts.joined(separator: " "); if !p.isEmpty { e.append(p); show.append(p) } }
            for p in parts {
                let t = Self.tokens(p)
                w += t
                if !isQuoted, !t.isEmpty { show.append(p.trimmingCharacters(in: .punctuationCharacters)); if t.count > 1 { e.append(p.trimmingCharacters(in: .punctuationCharacters)) } }
            }
        }
        words = Array(w.prefix(12)); exact = e; shown = show.filter { !$0.isEmpty }
    }
    /// Languages without spaces are taken sign by sign.
    static func spaced(_ s: String) -> String {
        guard s.utf16.contains(where: { $0 > 0x590 }) else { return s }
        var out = "", last = false
        for c in s.unicodeScalars {
            // The points of Hebrew and Arabic are seldom typed
            if (0x591...0x5BD).contains(c.value) || [0x5BF, 0x5C1, 0x5C2, 0x5C4, 0x5C5, 0x5C7, 0x640, 0x670].contains(c.value) || (0x64B...0x65F).contains(c.value) { continue }
            let isOne = (0x0E00...0x0EFF).contains(c.value) || (0x1000...0x109F).contains(c.value) || (0x1780...0x17FF).contains(c.value) || (0x2E80...0x9FFF).contains(c.value) || (0xAC00...0xD7AF).contains(c.value) || (0xF900...0xFAFF).contains(c.value) || (0x20000...0x3FFFF).contains(c.value)
            if isOne || last { out += " " }
            out.unicodeScalars.append(c)
            last = isOne
        }
        return out
    }
    /// Taken apart exactly as the index does it: letters, numbers and the marks that belong to them.
    static func tokens(_ s: String) -> [String] {
        spaced(s).unicodeScalars.split { c in
            switch c.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber, .privateUse, .nonspacingMark, .spacingMark, .enclosingMark: false
            default: true
            }
        }.map { String(String.UnicodeScalarView($0)) }
    }
    static let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
}

/// The text of all books, in an index that can be made again at any time.
public final class Search: @unchecked Sendable {
    private static let version: Int64 = 2
    static let piece = 2_000, lap = 120
    private let file: URL
    private let turn = NSLock()
    private var db: Database?
    /// Reads beside the writing.
    private var eyes: Database?
    private let look = NSLock()

    init(_ file: URL) { self.file = file }
    func open() throws {
        try turn.withLock {
            do { try begin() } catch {
                // It holds nothing that is not in the books
                db?.close(); db = nil
                for e in ["", "-wal", "-shm"] { unlink(file.path + e) }
                try begin()
            }
            eyes = try Database(file, readOnly: true)
        }
    }
    private func begin() throws {
        let d = try Database(file)
        chmod(file.path, 0o600)
        try d.run("pragma journal_mode=wal"); try d.run("pragma synchronous=normal")
        if try d.number("pragma user_version") != Self.version || d.string("pragma quick_check(1)") != "ok" {
            guard try d.number("select count(*) from sqlite_master") == 0 else { d.close(); throw Trouble.damaged }
            try d.whole {
                try d.run("create virtual table words using fts5(t, content='', detail=none, tokenize=\"unicode61 remove_diacritics 2 categories 'L* N* Co M*'\")")
                try d.run("create table pieces(id integer primary key, book integer not null, part integer not null, at integer not null)")
                try d.run("create index pieces_book on pieces(book)")
                try d.run("create table done(book integer primary key, sha text not null)")
                try d.run("pragma user_version=\(Self.version)")
            }
        }
        db = d
    }
    func close() { look.withLock { eyes?.close(); eyes = nil }; turn.withLock { db?.close(); db = nil } }

    func known() throws -> [Int64: String] { try turn.withLock { var o: [Int64: String] = [:]; try db?.query("select book, sha from done") { o[$0.int(0)] = $0.text(1) }; return o } }
    /// One book, whole or not at all.
    func put(_ book: Int64, sha: String, _ f: Form) throws {
        // The text is made ready before the lock is taken
        var rows: [(Int, Int, String)] = []
        for n in f.head.parts.indices {
            let p = try f.part(n), all = p.text.length
            var at = 0
            while at < all {
                let end = min(all, at + Self.piece + Self.lap)
                rows.append((n, at, Question.spaced(p.plain.substring(with: NSRange(location: at, length: end - at)))))
                at += Self.piece
            }
        }
        try turn.withLock {
            guard let db else { throw Trouble("The search is closed.") }
            try db.whole {
                try db.run("delete from pieces where book=?", [.int(book)])
                for (part, at, t) in rows {
                    try db.run("insert into words(t) values(?)", [.text(t)])
                    try db.run("insert into pieces(id, book, part, at) values(?,?,?,?)", [.int(db.newRow), .int(book), .int(Int64(part)), .int(Int64(at))])
                }
                try db.run("insert or replace into done values(?,?)", [.int(book), .text(sha)])
            }
        }
    }
    /// The words of a removed book stay in the index without a place, until more than half of it is such; then it is made anew.
    func remove(_ book: Int64) throws { try turn.withLock { guard let db else { return }; try db.whole { try db.run("delete from pieces where book=?", [.int(book)]); try db.run("delete from done where book=?", [.int(book)]) } } }
    var isMostlyEmpty: Bool { turn.withLock { guard let db, let most = try? db.number("select coalesce(max(id), 0) from pieces"), let n = try? db.number("select count(*) from pieces") else { return false }; return most > 20_000 && n * 2 < most } }
    func clear() throws { close(); for e in ["", "-wal", "-shm"] { unlink(file.path + e) }; try open() }

    /// Books with passages that have all the words, those with most first.
    func find(_ q: Question) throws -> [(book: Int64, count: Int, pieces: [Place])] {
        guard !q.isEmpty else { return [] }
        let ask = q.words.enumerated().map { "\"" + $1.replacingOccurrences(of: "\"", with: "\"\"") + "\"" + ($0 == q.words.count - 1 ? "*" : "") }.joined(separator: " ")
        return try look.withLock {
            guard let eyes else { return [] }
            var out: [Int64: (Int, [Place])] = [:]
            do {
                try eyes.query("select p.book, p.part, p.at from words w join pieces p on p.id=w.rowid where words match ?", [.text(ask)]) { r in
                    let b = r.int(0)
                    var x = out[b] ?? (0, [])
                    x.0 += 1
                    if x.1.count < 200 { x.1.append(Place(Int(r.int(1)), Int(r.int(2)))) }
                    out[b] = x
                }
            } catch let f as Database.Fault where f.code & 0xFF == SQLITE_INTERRUPT { throw CancellationError() }
            return out.map { ($0.key, $0.value.0, $0.value.1.sorted()) }.sorted { ($1.count, $0.book) < ($0.count, $1.book) }
        }
    }
    /// Ends a search that nobody waits for any more.
    func stop() { eyes?.interrupt() }

    /// The first passages of a book, looked at in its own text.
    static func hits(_ q: Question, in f: Form, book: Int64, pieces: [Place], most: Int) -> [Hit] {
        var out: [Hit] = [], last: Place?
        for x in pieces {
            guard out.count < most, let p = try? f.part(x.part) else { break }
            let r = NSRange(location: min(x.at, p.text.length), length: min(piece + lap, max(0, p.text.length - x.at)))
            guard let h = hit(q, p, r, book) , last.map({ $0 < h.place }) ?? true else { continue }
            last = h.place
            out.append(h)
        }
        return out
    }
    private static func hit(_ q: Question, _ p: Part, _ r: NSRange, _ book: Int64) -> Hit? {
        for e in q.exact where p.plain.range(of: e, options: Question.options, range: r).location == NSNotFound { return nil }
        guard let f = q.shown.first else { return nil }
        let at = p.plain.range(of: q.exact.first ?? f, options: Question.options, range: r)
        guard at.location != NSNotFound else { return nil }
        return show(p, at, q.shown, book)
    }
    private static func show(_ p: Part, _ at: NSRange, _ words: [String], _ book: Int64) -> Hit {
        var a = max(0, at.location - 60)
        // From the beginning of a word
        while a > 0, a < at.location, !(p.text.character(at: a - 1) == 32 || p.text.character(at: a - 1) == 10) { a += 1 }
        var b = min(p.text.length, at.location + at.length + 110)
        while b < p.text.length, b > at.location + at.length + 80, !(p.text.character(at: b) == 32 || p.text.character(at: b) == 10) { b -= 1 }
        let line = String(p.words(a, b).map { $0.isNewline || $0 == "\u{FFFC}" ? " " : $0 }), n = Part.simple(line) as NSString
        var bold: [Range<Int>] = []
        for w in words {
            var from = 0
            while bold.count < 20, from < n.length {
                let r = n.range(of: w, options: Question.options, range: NSRange(location: from, length: n.length - from))
                guard r.location != NSNotFound, r.length > 0 else { break }
                bold.append(r.location..<r.location + r.length)
                from = r.location + r.length
            }
        }
        return Hit(book: book, place: Place(p.number, at.location), end: at.location + at.length, line: line, bold: bold.sorted { $0.lowerBound < $1.lowerBound })
    }

    /// Every place in one book where the words stand as they were typed.
    public static func inside(_ f: Form, _ words: String, most: Int = 2_000, isOver: () -> Bool = { false }) -> [Hit] {
        let w = Part.simple(words).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return [] }
        var out: [Hit] = []
        for n in f.head.parts.indices {
            if isOver() { return out }
            guard let p = try? f.part(n) else { continue }
            var from = 0
            while from < p.text.length, out.count < most {
                let r = p.plain.range(of: w, options: Question.options, range: NSRange(location: from, length: p.text.length - from))
                guard r.location != NSNotFound, r.length > 0 else { break }
                out.append(show(p, r, [w], 0))
                from = r.location + r.length
            }
            if out.count >= most { break }
        }
        return out
    }
}
