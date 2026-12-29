import Foundation
import SQLite3

/// Why the library cannot be used. Nothing is written in either case.
public enum LibraryProblem: Error, Equatable, Sendable {
    /// Made by a newer version of the app.
    case newer
    /// Damaged or gone, with the safety copies that are sound, newest first.
    case damaged(copies: [String])
    case unusable(String)
}

public enum Reading: Int, Codable, CaseIterable, Sendable {
    case new, reading, finished
    public var name: String { switch self { case .new: "To read"; case .reading: "Reading"; case .finished: "Finished" } }
}

/// A book on the shelf.
public struct Book: Codable, Hashable, Identifiable, Sendable {
    public var id: Int64 = 0
    public var sha: String, file: String, kind: BookKind
    public var title: String, author = "", series = "", number: Double? = nil, language = "", year = ""
    public var tags: [String] = []
    public var state = Reading.new
    public var added: Date = .now, opened: Date? = nil, finished: Date? = nil
    /// How much was read, from 0 to 1.
    public var done = 0.0, length = 0
    public var marks = 0
    /// The author as shelves sort: family name first.
    public var sortAuthor: String {
        if author.contains(",") { return author }
        let w = author.split(separator: " ")
        return w.count > 1 ? "\(w.last!), \(w.dropLast().joined(separator: " "))" : author
    }
    public var sortTitle: String {
        for a in ["The ", "A ", "An ", "Der ", "Die ", "Das ", "Le ", "La ", "Les ", "El ", "Los "] where title.hasPrefix(a) && title.count > a.count { return String(title.dropFirst(a.count)) }
        return title
    }
}
public struct Collection: Codable, Hashable, Identifiable, Sendable { public var id: Int64, name: String, books: Set<Int64> }

/// How books look. One for all of them.
public struct Look: Codable, Hashable, Sendable {
    public enum Face: String, Codable, CaseIterable, Sendable {
        case serif, charter, georgia, palatino, sans, avenir, rounded, mono
        public var name: String { switch self { case .serif: "New York"; case .charter: "Charter"; case .georgia: "Georgia"; case .palatino: "Palatino"; case .sans: "San Francisco"; case .avenir: "Avenir Next"; case .rounded: "Rounded"; case .mono: "Typewriter" } }
    }
    public enum Paper: String, Codable, CaseIterable, Sendable { case light, sepia, dark; public var name: String { rawValue.capitalized } }
    public enum Columns: Int, Codable, CaseIterable, Sendable { case auto = 0, one, two; public var name: String { ["Automatic", "One", "Two"][rawValue] } }
    public var face = Face.serif, size = 18.0, spacing = 1.45, margin = 1.0
    public var paper = Paper.light, columns = Columns.auto, scrolls = false, justifies = false
    /// For pages of a PDF.
    public var zoom = 1.0
    public init() {}
    public static let sizes = 10.0...48, spacings = 1.0...2.4, margins = 0.3...2.5, zooms = 1.0...5
    var sound: Look {
        func fit(_ x: Double, _ r: ClosedRange<Double>, _ d: Double) -> Double { x.isFinite ? min(r.upperBound, max(r.lowerBound, x)) : d }
        var l = self
        l.size = fit(size, Self.sizes, 18); l.spacing = fit(spacing, Self.spacings, 1.45); l.margin = fit(margin, Self.margins, 1); l.zoom = fit(zoom, Self.zooms, 1)
        return l
    }
}
public struct Habits: Codable, Hashable, Sendable {
    /// Minutes a day; nil when there is no goal.
    public var goal: Int?
    /// Letters a minute.
    public var pace = 1_100.0
    public var voice: String?, speed = 0.5
    public init() {}
}
public struct Day: Hashable, Sendable { public let day: String, seconds: Double }

/// The library on the disk: the books, and everything the user made. All calls are short, except the safety copy.
public final class Library: @unchecked Sendable {
    static let version = 1
    static let mark: Int64 = 0x4E42_4F4B // "NBOK"
    let place: URL
    var file: URL { place.appendingPathComponent("library.sqlite") }
    var copies: URL { place.appendingPathComponent("Safety copies", isDirectory: true) }
    private let turn = NSRecursiveLock()
    private var db: Database?
    init(_ place: URL) { self.place = place }
    private func base() throws -> Database { guard let db else { throw Trouble("The library is not open.") }; return db }
    var isOpen: Bool { turn.withLock { db != nil } }

    // MARK: Opening

    static func exists(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 }
    /// What is wrong with a file, without changing it. Nil when it is sound.
    static func check(_ u: URL) -> LibraryProblem? {
        do {
            // Read only, so that nothing is repaired or written on the way
            let d = try Database(u, readOnly: true)
            defer { d.close() }
            let v = try d.number("pragma user_version"), m = try d.number("pragma application_id")
            if m != 0, m != mark { return .damaged(copies: []) }
            if v > version { return .newer }
            guard v == version, try d.string("pragma quick_check(1)") == "ok" else { return .damaged(copies: []) }
            return nil
        } catch let f as Database.Fault { return f.isDamage || f.code & 0xFF == SQLITE_ERROR ? .damaged(copies: []) : .unusable(f.text) } catch { return .unusable(error.localizedDescription) }
    }
    private static func isBlank(_ u: URL) -> Bool {
        guard let d = try? Database(u, readOnly: true) else { return false }
        defer { d.close() }
        return (try? d.number("select count(*) from sqlite_master")) == 0
    }
    func soundCopies() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? []).filter { $0.hasPrefix("library ") && $0.hasSuffix(".sqlite") }.sorted(by: >).filter { Self.check(copies.appendingPathComponent($0)) == nil }
    }
    func open() throws {
        try turn.withLock {
            // An app that was ended while it made its first library leaves an empty file
            let isThere = Self.exists(file) && !(Self.isBlank(file) && soundCopies().isEmpty)
            if isThere {
                switch Self.check(file) {
                case nil: break
                case .damaged?: throw LibraryProblem.damaged(copies: soundCopies())
                case let p?: throw p
                }
            } else if !Self.exists(file) {
                // The library is gone but its copies are not: do not begin an empty one over them
                let c = soundCopies()
                if !c.isEmpty { throw LibraryProblem.damaged(copies: c) }
                let f = Darwin.open(file.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard f >= 0 else { throw LibraryProblem.unusable(Trouble.system().text) }
                Darwin.close(f)
            }
            let d = try Database(file)
            try d.run("pragma journal_mode=wal"); try d.run("pragma synchronous=full"); try d.run("pragma fullfsync=on"); try d.run("pragma foreign_keys=on")
            if !isThere { try Self.make(d) }
            db = d
        }
    }
    func close() { turn.withLock { db?.close(); db = nil } }
    private static func make(_ d: Database) throws {
        try d.whole {
            try d.run("""
            create table books(id integer primary key autoincrement, sha text not null unique, file text not null, kind text not null, title text not null, author text not null default '', series text not null default '', number real,
              language text not null default '', year text not null default '', tags text not null default '[]', state integer not null default 0, added real not null, opened real, finished real,
              done real not null default 0, length integer not null default 0, place text)
            """)
            try d.run("""
            create table marks(id integer primary key autoincrement, book integer not null references books(id) on delete cascade, colour integer, part integer not null, start integer not null, "end" integer not null,
              words text not null, before text not null, after text not null, print text not null, note text not null default '', chapter text not null default '', made real not null, changed real not null)
            """)
            try d.run("create index marks_book on marks(book, part, start)")
            try d.run("create table collections(id integer primary key autoincrement, name text not null)")
            try d.run("create table members(collection integer not null references collections(id) on delete cascade, book integer not null references books(id) on delete cascade, primary key(collection, book)) without rowid")
            try d.run("create table days(day text not null, book integer not null, seconds real not null, primary key(day, book)) without rowid")
            try d.run("create table settings(name text primary key, value text not null) without rowid")
            try d.run("pragma application_id=\(mark)")
            try d.run("pragma user_version=\(version)")
        }
    }

    // MARK: Safety copies

    public static func day(_ d: Date = .now) -> String { let c = Calendar.current.dateComponents([.year, .month, .day], from: d); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
    /// One for each day, the last seven; at the end of a day of use it is made anew. Complete and sound before it gets its name.
    func keepCopy(renews: Bool, day: String = Library.day()) throws {
        try turn.withLock {
            let db = try base(), name = "library \(day).sqlite", to = copies.appendingPathComponent(name)
            if !renews, Self.exists(to) { return }
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let part = copies.appendingPathComponent(".part-\(UUID().uuidString)")
            defer { unlink(part.path) }
            try db.run("vacuum into ?", [.text(part.path)])
            chmod(part.path, 0o600)
            guard Self.check(part) == nil else { throw Trouble("The safety copy could not be made.") }
            let f = Darwin.open(part.path, O_RDONLY | O_CLOEXEC)
            if f >= 0 { _ = fcntl(f, F_FULLFSYNC); Darwin.close(f) }
            guard Darwin.rename(part.path, to.path) == 0 else { throw Trouble.system() }
            for old in ((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? []).filter({ $0.hasPrefix("library ") && $0.hasSuffix(".sqlite") }).sorted(by: >).dropFirst(7) { unlink(copies.appendingPathComponent(old).path) }
        }
    }
    /// Puts the damaged library aside, never away, and takes a safety copy or an empty one instead.
    func replace(with copy: String?) throws {
        try turn.withLock {
            close()
            if let c = copy { guard !c.contains("/"), Self.check(copies.appendingPathComponent(c)) == nil else { throw Trouble("This safety copy cannot be used.") } }
            let aside = place.appendingPathComponent("Set aside \(Self.day()) \(UUID().uuidString.prefix(4))", isDirectory: true)
            try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            // First all of it is there twice, and only then it goes here: the file and its log are one library, also when the app ends in between
            let ends = ["", "-wal", "-shm"]
            for end in ends { let a = place.appendingPathComponent("library.sqlite" + end); if Self.exists(a) { try FileManager.default.copyItem(at: a, to: aside.appendingPathComponent("library.sqlite" + end)) } }
            for end in ends { let a = place.appendingPathComponent("library.sqlite" + end); if Self.exists(a), unlink(a.path) != 0 { throw Trouble.system() } }
            if let c = copy {
                let part = place.appendingPathComponent(".part-\(UUID().uuidString)")
                try FileManager.default.copyItem(at: copies.appendingPathComponent(c), to: part)
                chmod(part.path, 0o600)
                guard renamex_np(part.path, file.path, UInt32(RENAME_EXCL)) == 0 else { let e = Trouble.system(); unlink(part.path); throw e }
            } else if Self.exists(copies) {
                // An empty library is what the user chose; the copies go aside with the old one
                guard Darwin.rename(copies.path, aside.appendingPathComponent("Safety copies").path) == 0 else { throw Trouble.system() }
            }
        }
    }

    // MARK: Books

    private static let columns = "id, sha, file, kind, title, author, series, number, language, year, tags, state, added, opened, finished, done, length, (select count(*) from marks where book=books.id)"
    private static func book(_ r: Database.Row) -> Book {
        func date(_ n: Int32) -> Date? { r.isNull(n) ? nil : Date(timeIntervalSince1970: r.real(n)) }
        var b = Book(sha: r.text(1), file: r.text(2), kind: BookKind(rawValue: r.text(3)) ?? .text, title: r.text(4))
        b.id = r.int(0); b.author = r.text(5); b.series = r.text(6); b.number = r.isNull(7) ? nil : r.real(7); b.language = r.text(8); b.year = r.text(9)
        b.tags = (try? JSONDecoder().decode([String].self, from: Data(r.text(10).utf8))) ?? []
        b.state = Reading(rawValue: Int(r.int(11))) ?? .new; b.added = date(12) ?? .now; b.opened = date(13); b.finished = date(14)
        b.done = r.real(15); b.length = Int(r.int(16)); b.marks = Int(r.int(17))
        return b
    }
    public func books() throws -> [Book] { try turn.withLock { var out: [Book] = []; try base().query("select \(Self.columns) from books order by id") { out.append(Self.book($0)) }; return out } }
    public func book(_ id: Int64) throws -> Book? { try turn.withLock { var b: Book?; try base().query("select \(Self.columns) from books where id=?", [.int(id)]) { b = Self.book($0) }; return b } }
    func book(sha: String) throws -> Book? { try turn.withLock { var b: Book?; try base().query("select \(Self.columns) from books where sha=?", [.text(sha)]) { b = Self.book($0) }; return b } }
    private static func json(_ x: some Encodable) -> String { (try? JSONEncoder().encode(x)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }
    private static func values(_ b: Book) -> [Database.Value] {
        [.text(b.file), .text(b.kind.rawValue), .text(b.title), .text(b.author), .text(b.series), .maybe(b.number), .text(b.language), .text(b.year), .text(json(b.tags)), .int(Int64(b.state.rawValue)), .maybe(b.opened?.timeIntervalSince1970), .maybe(b.finished?.timeIntervalSince1970), .real(b.done), .int(Int64(b.length))]
    }
    /// The book with its place and notes, all or nothing.
    func add(_ b: Book, place: String? = nil, marks: [Mark] = []) throws -> Book {
        try turn.withLock {
            let db = try base()
            return try db.whole {
                try db.run("insert into books(file, kind, title, author, series, number, language, year, tags, state, opened, finished, done, length, sha, added, place) values(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", Self.values(b) + [.text(b.sha), .real(b.added.timeIntervalSince1970), .maybe(place)])
                var n = b
                n.id = db.newRow
                for var m in marks { m.book = n.id; _ = try insert(db, m) }
                n.marks = marks.count
                return n
            }
        }
    }
    /// What the user may change of a book; its marks, copy and place stay as they are.
    public func update(_ b: Book) throws {
        try turn.withLock { try base().run("update books set file=?, kind=?, title=?, author=?, series=?, number=?, language=?, year=?, tags=?, state=?, opened=?, finished=?, done=?, length=? where id=?", Self.values(b) + [.int(b.id)]) }
    }
    func remove(_ id: Int64) throws { try turn.withLock { let db = try base(); try db.whole { try db.run("delete from books where id=?", [.int(id)]) } } }

    /// Where the user reads, written like a bookmark so that it is found again.
    public func reading(_ book: Int64) throws -> Mark? { try turn.withLock { try base().string("select place from books where id=?", [.int(book)]).flatMap { try? JSONDecoder().decode(Mark.self, from: Data($0.utf8)) } } }
    public func setReading(_ book: Int64, _ m: Mark, done: Double, state: Reading, finished: Date?) throws {
        try turn.withLock { try base().run("update books set place=?, done=?, state=?, finished=?, opened=? where id=?", [.text(Self.json(m)), .real(done), .int(Int64(state.rawValue)), .maybe(finished?.timeIntervalSince1970), .real(Date.now.timeIntervalSince1970), .int(book)]) }
    }

    // MARK: Marks

    private static let markColumns = "id, book, colour, part, start, \"end\", words, before, after, print, note, chapter, made, changed"
    private static func mark(_ r: Database.Row) -> Mark {
        var m = Mark(row: Int(r.int(3)), Int(r.int(4)), Int(r.int(5)), r.text(6), r.text(7), r.text(8), r.text(9))
        m.id = r.int(0); m.book = r.int(1); m.colour = r.isNull(2) ? nil : Colour(rawValue: Int(r.int(2))) ?? .yellow
        m.note = r.text(10); m.chapter = r.text(11); m.made = Date(timeIntervalSince1970: r.real(12)); m.changed = Date(timeIntervalSince1970: r.real(13))
        return m
    }
    private func insert(_ db: Database, _ m: Mark) throws -> Int64 {
        try db.run("insert into marks(book, colour, part, start, \"end\", words, before, after, print, note, chapter, made, changed) values(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                   [.int(m.book), m.colour.map { .int(Int64($0.rawValue)) } ?? .null, .int(Int64(m.part)), .int(Int64(m.start)), .int(Int64(m.end)), .text(m.words), .text(m.before), .text(m.after), .text(m.print), .text(m.note), .text(m.chapter), .real(m.made.timeIntervalSince1970), .real(m.changed.timeIntervalSince1970)])
        return db.newRow
    }
    /// Of one book in its order, or of all.
    public func marks(_ book: Int64? = nil) throws -> [Mark] {
        try turn.withLock { var out: [Mark] = []; try base().query("select \(Self.markColumns) from marks \(book == nil ? "" : "where book=?") order by book, part, start, id", book.map { [.int($0)] } ?? []) { out.append(Self.mark($0)) }; return out }
    }
    public func add(_ m: Mark) throws -> Mark { try turn.withLock { var n = m; n.id = try insert(try base(), m); return n } }
    public func update(_ m: Mark) throws {
        try turn.withLock {
            let db = try base()
            try db.run("update marks set colour=?, note=?, changed=? where id=?", [m.colour.map { .int(Int64($0.rawValue)) } ?? .null, .text(m.note), .real(Date.now.timeIntervalSince1970), .int(m.id)])
            guard db.changes == 1 else { throw Trouble("This highlight is no longer in the library.") }
        }
    }
    public func remove(mark id: Int64) throws { try turn.withLock { try base().run("delete from marks where id=?", [.int(id)]) } }
    /// Puts a removed one back under its own number.
    public func putBack(_ m: Mark) throws -> Mark { try add(m) }

    // MARK: Collections

    public func collections() throws -> [Collection] {
        try turn.withLock {
            var out: [Collection] = []
            let db = try base()
            try db.query("select id, name from collections") { out.append(Collection(id: $0.int(0), name: $0.text(1), books: [])) }
            var at = Dictionary(uniqueKeysWithValues: out.enumerated().map { ($1.id, $0) })
            try db.query("select collection, book from members") { r in if let k = at[r.int(0)] { out[k].books.insert(r.int(1)) } }
            at = [:]
            return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
    public func makeCollection(_ name: String, _ books: [Int64] = []) throws -> Int64 {
        try turn.withLock { let db = try base(); return try db.whole { try db.run("insert into collections(name) values(?)", [.text(name)]); let id = db.newRow; for b in books { try db.run("insert or ignore into members values(?,?)", [.int(id), .int(b)]) }; return id } }
    }
    public func rename(collection id: Int64, _ name: String) throws { try turn.withLock { try base().run("update collections set name=? where id=?", [.text(name), .int(id)]) } }
    public func remove(collection id: Int64) throws { try turn.withLock { try base().run("delete from collections where id=?", [.int(id)]) } }
    public func set(_ books: [Int64], in collection: Int64, _ isIn: Bool) throws {
        try turn.withLock { let db = try base(); try db.whole { for b in books { try db.run(isIn ? "insert or ignore into members values(?,?)" : "delete from members where collection=? and book=?", [.int(collection), .int(b)]) } } }
    }

    // MARK: Days and settings

    public func read(_ seconds: Double, of book: Int64, on day: String = Library.day()) throws {
        guard seconds > 0, seconds < 86_400 else { return }
        try turn.withLock { try base().run("insert into days values(?,?,?) on conflict(day, book) do update set seconds=seconds+excluded.seconds", [.text(day), .int(book), .real(seconds)]) }
    }
    public func days(since: String) throws -> [Day] { try turn.withLock { var out: [Day] = []; try base().query("select day, sum(seconds) from days where day>=? group by day order by day", [.text(since)]) { out.append(Day(day: $0.text(0), seconds: $0.real(1))) }; return out } }
    private func setting<T: Decodable>(_ name: String, _ t: T.Type) -> T? { turn.withLock { (try? base().string("select value from settings where name=?", [.text(name)])).flatMap { $0 }.flatMap { try? JSONDecoder().decode(t, from: Data($0.utf8)) } } }
    private func set(_ name: String, _ x: some Encodable) throws { try turn.withLock { try base().run("insert or replace into settings values(?,?)", [.text(name), .text(Self.json(x))]) } }
    public var look: Look { (setting("look", Look.self) ?? Look()).sound }
    public func set(look: Look) throws { try set("look", look.sound) }
    public var habits: Habits {
        var h = setting("habits", Habits.self) ?? Habits()
        if !h.pace.isFinite || !(100...20_000).contains(h.pace) { h.pace = 1_100 }
        if let g = h.goal, !(1...1_440).contains(g) { h.goal = nil }
        if !h.speed.isFinite || !(0...1).contains(h.speed) { h.speed = 0.5 }
        return h
    }
    public func set(habits: Habits) throws { try set("habits", habits) }
}
extension Mark {
    init(row part: Int, _ start: Int, _ end: Int, _ words: String, _ before: String, _ after: String, _ print: String) { (self.part, self.start, self.end, self.words, self.before, self.after, self.print) = (part, start, end, words, before, after, print) }
}
