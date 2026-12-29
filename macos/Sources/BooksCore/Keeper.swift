import Darwin
import Foundation

/// Where removed books go. The tests have one of their own.
public protocol TrashCan: Sendable { func put(_ u: URL) throws -> URL? }
public struct MacTrash: TrashCan {
    public init() {}
    public func put(_ u: URL) throws -> URL? { var out: NSURL?; try FileManager.default.trashItem(at: u, resultingItemURL: &out); return out as URL? }
}

/// Everything around the books: adding, reading forms, pictures, removing. Calls may take long; none belongs on the main thread but those of `library`.
public final class Keeper: @unchecked Sendable {
    public enum Added: Sendable { case new(Book), there(Book), back(Book, marks: Int) }
    /// What goes into the Trash beside a book, so that it can come back.
    struct Slip: Codable {
        var version = 1
        var book: Book
        var place: String?
        var marks: [Mark]
        var collections: [String]
        /// The folder may come from anywhere: numbers and lengths that no library of ours would have are taken out.
        var sound: Slip {
            var s = self
            func date(_ d: Date) -> Date { (0...Date.now.timeIntervalSince1970 + 86_400).contains(d.timeIntervalSince1970) ? d : .now }
            s.book.title = book.title.tidy(1_000); s.book.author = book.author.tidy(1_000); s.book.series = book.series.tidy(1_000)
            s.book.language = book.language.tidy(40); s.book.year = book.year.tidy(100)
            s.book.number = book.number.flatMap { $0.isFinite && abs($0) < 1_000_000 ? $0 : nil }
            s.book.tags = book.tags.prefix(100).map { $0.tidy(200) }.filter { !$0.isEmpty }
            s.book.added = date(book.added); s.book.opened = book.opened.map(date); s.book.finished = book.finished.map(date)
            s.place = place.flatMap { $0.utf8.count < 20_000 ? $0 : nil }
            s.collections = collections.prefix(200).map { $0.tidy(200) }.filter { !$0.isEmpty }
            s.marks = marks.prefix(200_000).map { m in
                var n = m
                if !(0..<200_000).contains(m.part) || m.start < 0 || m.end < m.start || m.end > Limits.letters { (n.part, n.start, n.end, n.print) = (0, 0, 0, "") }
                n.words = String(m.words.prefix(1_000_000)); n.note = String(m.note.prefix(1_000_000)); n.chapter = m.chapter.tidy(300)
                n.before = String(m.before.prefix(200)); n.after = String(m.after.prefix(200)); n.print = String(n.print.prefix(64))
                n.made = date(m.made); n.changed = date(m.changed)
                return n
            }
            return s
        }
    }
    static let slip = "novrin-book.json", notes = "Highlights and notes.md"

    public let place: URL, library: Library, search: Search
    private let trash: any TrashCan
    /// One helper for new books and one for the open book, so that a slow new one does not hold up reading.
    private let adder: ReaderHost, viewer: ReaderHost
    private var lock: Int32 = -1
    private let turn = NSLock()
    /// The file of the open book, for its pictures.
    private var opened: (sha: String, data: Data, zip: Zip?)?

    public init(place: URL, program: URL, trash: any TrashCan = MacTrash(), patience: ReaderHost.Patience = .init()) {
        self.place = place; self.trash = trash
        library = Library(place)
        search = Search(place.appendingPathComponent("Cache.noindex/search.sqlite"))
        adder = ReaderHost(program: program, patience: patience); viewer = ReaderHost(program: program, patience: patience)
    }
    private var books: URL { place.appendingPathComponent("Books", isDirectory: true) }
    private var forms: URL { place.appendingPathComponent("Cache.noindex/forms", isDirectory: true) }
    private var covers: URL { place.appendingPathComponent("Cache.noindex/covers", isDirectory: true) }
    private static func folder(_ u: URL) throws { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }

    // MARK: Starting and stopping

    /// False when another running app has this library. Before anything else.
    public func claim() throws -> Bool {
        try Self.folder(place)
        chmod(place.path, 0o700)
        let f = Darwin.open(place.appendingPathComponent(".lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard f >= 0 else { throw Trouble.system() }
        // An app that is just quitting, or a helper that is just starting, holds it for a moment
        var tries = 0
        while flock(f, LOCK_EX | LOCK_NB) != 0 { tries += 1; if tries > 10 { Darwin.close(f); return false }; usleep(50_000) }
        lock = f
        return true
    }
    /// Throws a `LibraryProblem` when the library cannot be used.
    public func open() throws {
        try library.open()
        for u in [books, forms, covers] { try Self.folder(u) }
        var u = place.appendingPathComponent("Cache.noindex"), v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        // What an ended app left half done
        for f in (try? FileManager.default.contentsOfDirectory(atPath: books.path)) ?? [] where f.hasPrefix(".part-") { try? FileManager.default.removeItem(at: books.appendingPathComponent(f)) }
        try? FileManager.default.removeItem(at: place.appendingPathComponent("Leaving"))
        forget()
        try search.open()
    }
    public func replaceLibrary(with copy: String?) throws { try library.replace(with: copy); try open() }
    public func keepCopy(renews: Bool) throws { try library.keepCopy(renews: renews) }
    public func stop() {
        if library.isOpen { try? library.keepCopy(renews: true); forget() }
        adder.stop(); viewer.stop()
        search.stop(); search.close(); library.close()
        if lock >= 0 { Darwin.close(lock); lock = -1 }
    }
    public func stopAdding() { adder.stop() }

    // MARK: Files

    /// Reads a file of the user, whole. Never waits for ever: a disk that gives nothing for a while is given up.
    static func read(_ u: URL, most: Int = Limits.file, patience: Double = 60) throws -> Data {
        final class Box: @unchecked Sendable { let turn = NSLock(); var steps = 0, result: Result<Data, any Error>? }
        let box = Box()
        let t = Thread {
            let r = Result { () throws -> Data in
                // A pipe under the name of a book must not hold anything up
                let f = Darwin.open(u.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
                guard f >= 0 else { throw Trouble("The file cannot be read: \(Trouble.system().text).") }
                defer { Darwin.close(f) }
                var s = stat()
                guard fstat(f, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { throw Trouble("This is not a file.") }
                guard s.st_size <= most else { throw Trouble("The file is larger than \(most >> 20) MB. That is more than Novrin Books opens.") }
                var d = Data(), b = [UInt8](repeating: 0, count: 1 << 20)
                d.reserveCapacity(Int(s.st_size))
                while true {
                    let n = Darwin.read(f, &b, b.count)
                    if n < 0 { if errno == EINTR { continue }; throw Trouble("The file cannot be read: \(Trouble.system().text).") }
                    if n == 0 { return d }
                    d.append(contentsOf: b[0..<n])
                    box.turn.withLock { box.steps += 1 }
                    guard d.count <= most else { throw Trouble("The file grows while it is read.") }
                }
            }
            box.turn.withLock { box.result = r }
        }
        t.stackSize = 1 << 20
        t.start()
        var last = -1, since = ProcessInfo.processInfo.systemUptime, wait: UInt32 = 200
        while true {
            let (n, r) = box.turn.withLock { (box.steps, box.result) }
            if let r { return try r.get() }
            let now = ProcessInfo.processInfo.systemUptime
            if n != last { last = n; since = now } else if now - since > patience { throw Trouble("The disk or server with the file does not answer.") }
            usleep(wait)
            wait = min(20_000, wait * 2)
        }
    }
    /// Complete on the disk before it gets its name.
    static func write(_ d: Data, to u: URL, isKept: Bool) throws {
        let part = u.deletingLastPathComponent().appendingPathComponent(".part-\(UUID().uuidString)")
        let f = Darwin.open(part.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard f >= 0 else { throw Trouble.system() }
        var fault: Trouble?
        d.withUnsafeBytes { p in var at = 0; while at < p.count { let n = Darwin.write(f, p.baseAddress! + at, min(p.count - at, 1 << 24)); if n < 0 { if errno == EINTR { continue }; fault = .system(); return }; at += n } }
        if fault == nil, isKept, fcntl(f, F_FULLFSYNC) != 0, fsync(f) != 0 { fault = .system() }
        Darwin.close(f)
        if fault == nil, Darwin.rename(part.path, u.path) != 0 { fault = .system() }
        if let fault { unlink(part.path); throw fault }
    }
    /// The files that may be books in what was dropped. Links inside folders are not followed.
    public static func gather(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        for u in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isFolder), isFolder.boolValue else { out.append(u); continue }
            // An EPUB that is a folder is one book, and named as such
            func isBook(_ x: URL) -> Bool { Library.exists(x.appendingPathComponent(slip)) || ["epub", "ibooks"].contains(x.pathExtension.lowercased()) }
            if isBook(u) { out.append(u); continue }
            var seen = 0
            let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let x = e?.nextObject() as? URL, seen < 200_000, out.count < 20_000 {
                seen += 1
                var isInner: ObjCBool = false
                if (try? x.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true, FileManager.default.fileExists(atPath: x.path, isDirectory: &isInner), isInner.boolValue, isBook(x) { out.append(x); e?.skipDescendants(); continue }
                if Convert.endings.contains(x.pathExtension.lowercased()), (try? x.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(x) }
            }
        }
        return out
    }

    // MARK: Adding

    public func add(_ u: URL) throws -> Added {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: u.path, isDirectory: &isFolder), isFolder.boolValue { return try putBack(u) }
        return try add(Self.read(u), name: u.lastPathComponent, nil)
    }
    private func add(_ d: Data, name: String, _ slip: Slip?) throws -> Added {
        let sha = Digest.hex(d)
        if var b = try library.book(sha: sha) {
            // Its copy may be gone; now it is there again
            if (try? original(b)) == nil { b.file = try keep(d, sha, name); try library.update(b) }
            // A book that was not opened yet also gets the place where the user read
            if let slip, b.opened == nil, b.state == .new, let p = slip.place.flatMap({ try? JSONDecoder().decode(Mark.self, from: Data($0.utf8)) }) { try library.setReading(b.id, p, done: slip.book.done.isFinite ? min(1, max(0, slip.book.done)) : 0, state: slip.book.state, finished: slip.book.finished) }
            if let slip { let n = try carry(slip, into: b); return .back(try library.book(b.id) ?? b, marks: n) }
            return .there(b)
        }
        let form = try adder.form(d, name: name), f = try Form(form), h = f.head
        try f.check()
        try Self.write(form, to: cached(sha, h.kind), isKept: false)
        if let c = f.cover { try Self.write(c, to: covers.appendingPathComponent(sha + ".jpg"), isKept: false) }
        let file = try keep(d, sha, name)
        var b = Book(sha: sha, file: file, kind: h.kind, title: h.title)
        if let slip { b = slip.book; b.id = 0; b.sha = sha; b.file = file; b.kind = h.kind; b.tags = Array(b.tags.prefix(100)); b.done = b.done.isFinite ? min(1, max(0, b.done)) : 0 } else {
            b.author = h.authors.joined(separator: ", "); b.series = h.series ?? ""; b.number = h.number; b.language = h.language ?? ""; b.year = h.year ?? ""
        }
        b.length = f.length
        b = try library.add(b, place: slip?.place, marks: slip?.marks ?? [])
        if let slip { try enter(b, slip.collections) }
        try? search.put(b.id, sha: sha, f)
        return slip.map { .back(b, marks: $0.marks.count) } ?? .new(b)
    }
    private func enter(_ b: Book, _ names: [String]) throws {
        let all = try library.collections()
        for n in names.prefix(200) { if let c = all.first(where: { $0.name == n }) { try library.set([b.id], in: c.id, true) } else { _ = try library.makeCollection(String(n.prefix(200)), [b.id]) } }
    }
    /// Notes of a book that is on the shelf already: only those it does not have.
    private func carry(_ s: Slip, into b: Book) throws -> Int {
        let there = try library.marks(b.id)
        var n = 0
        for var m in s.marks where !there.contains(where: { ($0.part, $0.start, $0.end, $0.words, $0.note) == (m.part, m.start, m.end, m.words, m.note) && $0.colour == m.colour }) { m.book = b.id; _ = try library.add(m); n += 1 }
        try enter(b, s.collections)
        return n
    }
    /// Puts the copy into a folder of its own. A folder that is there already is used when its file is the same one.
    private func keep(_ d: Data, _ sha: String, _ name: String) throws -> String {
        var file = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while file.hasPrefix(".") { file.removeFirst() }
        if file.isEmpty { file = "Book" }
        while file.utf8.count > 200 { let e = (file as NSString).pathExtension; let s = (file as NSString).deletingPathExtension; file = String(s.dropLast(max(1, s.count / 10))) + (e.isEmpty || e.utf8.count > 20 ? "" : "." + e) }
        let home = books.appendingPathComponent(sha, isDirectory: true)
        if Library.exists(home) {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [] where !f.hasPrefix(".") { if let x = try? Self.read(home.appendingPathComponent(f)), Digest.hex(x) == sha { return f } }
            guard Darwin.rename(home.path, books.appendingPathComponent("damaged \(UUID().uuidString.prefix(8))").path) == 0 else { throw Trouble.system() }
        }
        let part = books.appendingPathComponent(".part-\(UUID().uuidString)", isDirectory: true)
        try Self.folder(part)
        do {
            try Self.write(d, to: part.appendingPathComponent(file), isKept: true)
            guard Darwin.rename(part.path, home.path) == 0 else { throw Trouble.system() }
        } catch { try? FileManager.default.removeItem(at: part); throw error }
        return file
    }
    private func path(_ b: Book) throws -> URL {
        // Both come from the library, and still must not lead anywhere else
        guard b.sha.count == 64, b.sha.allSatisfy(\.isHexDigit), !b.file.contains("/"), !b.file.hasPrefix("."), !b.file.isEmpty else { throw Trouble("The entry of the book is damaged.") }
        return books.appendingPathComponent(b.sha).appendingPathComponent(b.file)
    }
    public func file(_ b: Book) -> URL? { (try? path(b)).flatMap { Library.exists($0) ? $0 : nil } }
    private func original(_ b: Book) throws -> Data {
        let u = try path(b)
        guard Library.exists(u) else { throw Trouble("The copy of this book is missing. Add the same file again; your highlights and notes are still here.") }
        let d = try Self.read(u)
        guard Digest.hex(d) == b.sha else { throw Trouble("The copy of this book was changed or is damaged. Add the same file again; your highlights and notes are still here.") }
        return d
    }

    /// Copies no library knows: after beginning with an empty one, or going back to a safety copy.
    public func orphans() -> [URL] {
        guard let all = try? library.books() else { return [] }
        let known = Set(all.map(\.sha))
        return ((try? FileManager.default.contentsOfDirectory(atPath: books.path)) ?? []).filter { $0.count == 64 && !known.contains($0) }.compactMap { s in
            let u = books.appendingPathComponent(s)
            return (try? FileManager.default.contentsOfDirectory(atPath: u.path))?.first { !$0.hasPrefix(".") }.map { u.appendingPathComponent($0) }
        }
    }

    // MARK: Reading

    /// The text of a PDF comes from macOS and may differ in its next version, while the boxes of the letters are always asked for anew. So its form belongs to one version.
    private static let system = { let v = ProcessInfo.processInfo.operatingSystemVersion; return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" }()
    private func cached(_ sha: String, _ kind: BookKind) -> URL { forms.appendingPathComponent(sha + (kind == .pdf ? " \(Self.system)" : "") + ".form") }
    /// The reading form, from the cache or made again.
    public func form(_ b: Book) throws -> Form {
        let u = cached(b.sha, b.kind)
        if let d = try? Data(contentsOf: u, options: .mappedIfSafe), let f = try? Form(d), (try? f.check()) != nil { return f }
        let d = try viewer.form(original(b), name: b.file), f = try Form(d)
        try f.check()
        try? Self.write(d, to: u, isKept: false)
        if let c = f.cover { try? Self.write(c, to: covers.appendingPathComponent(b.sha + ".jpg"), isKept: false) }
        return f
    }
    public func cover(_ b: Book) -> Data? { try? Data(contentsOf: covers.appendingPathComponent(b.sha + ".jpg")) }
    private func open(_ b: Book) throws -> (Data, Zip?) {
        if let o = turn.withLock({ opened }), o.sha == b.sha { return (o.data, o.zip) }
        let d = try original(b), z = b.kind == .epub ? try Zip(d) : nil
        turn.withLock { opened = (b.sha, d, z) }
        return (d, z)
    }
    /// The app may forget the file of the open book.
    public func closeBook() { turn.withLock { opened = nil } }
    public func picture(_ b: Book, _ name: String, side: Int) throws -> Drawing {
        guard let z = try open(b).1, let d = try z.read(name, most: Limits.picture) else { throw Trouble("The picture is not in the book.") }
        return try viewer.picture(d, side: side)
    }
    public func page(_ b: Book, _ n: Int, width: Int) throws -> Drawing { try viewer.page(key: b.sha, n, width: width, open(b).0) }

    // MARK: Searching

    /// Books whose text is not in the index yet.
    public func unindexed() throws -> [Book] {
        if search.isMostlyEmpty { try search.clear() }
        let known = try search.known(), all = try library.books(), ids = Set(all.map(\.id))
        for (id, _) in known where !ids.contains(id) { try search.remove(id) }
        return all.filter { known[$0.id] != $0.sha }
    }
    public func index(_ b: Book) throws { try search.put(b.id, sha: b.sha, form(b)) }
    /// At most `most` books with up to three passages each.
    public func find(_ q: Question, most: Int = 60, isOver: () -> Bool = { false }) throws -> [Found] {
        let all = Dictionary(uniqueKeysWithValues: try library.books().map { ($0.id, $0) })
        var out: [Found] = []
        for (id, n, pieces) in try search.find(q) {
            if out.count >= most { break }
            if isOver() { throw CancellationError() }
            guard let b = all[id], let d = try? Data(contentsOf: cached(b.sha, b.kind), options: .mappedIfSafe), let f = try? Form(d) else { continue }
            let h = Search.hits(q, in: f, book: id, pieces: pieces, most: 3)
            if !h.isEmpty { out.append(Found(book: id, count: q.exact.isEmpty ? n : h.count, hits: h)) }
        }
        return out
    }

    // MARK: Removing

    /// When a PDF cannot be asked, its text is taken as not to be copied.
    public func mayCopy(_ b: Book) -> Bool { (try? form(b).head.mayCopy) ?? (b.kind != .pdf) }
    private var kept: URL { place.appendingPathComponent("Undo", isDirectory: true) }
    /// Copies of books on their way to the Trash, for Undo: macOS may not let an app read the Trash again. They go with the next removal, and when the app starts or ends.
    public func forget() { try? FileManager.default.removeItem(at: kept) }
    /// The book and its notes go into the Trash, in one folder that can come back. Nothing is taken out of the library before that worked.
    public func remove(_ b: Book, keepsSpare: Bool = false) throws -> URL? {
        let marks = try library.marks(b.id)
        var now = try library.book(b.id) ?? b
        let place = try library.reading(b.id).flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) }
        // Its own name could be that of the notes or the slip beside it
        let isTaken = [Self.slip, Self.notes].contains { $0.caseInsensitiveCompare(b.file) == .orderedSame }
        if isTaken { now.file = "Book " + b.file }
        let s = Slip(book: now, place: place, marks: marks, collections: try library.collections().filter { $0.books.contains(b.id) }.map(\.name))
        var name = b.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").tidy(80)
        while name.hasPrefix(".") { name.removeFirst() }
        while name.utf8.count > 200 { name.removeLast() }
        let box = self.place.appendingPathComponent("Leaving", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true), out = box.appendingPathComponent(name.isEmpty ? "Book" : name, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: box) }
        try Self.folder(out)
        let from = file(b)
        if let from { try FileManager.default.copyItem(at: from, to: out.appendingPathComponent(now.file)) }
        try Self.write(JSONEncoder().encode(s), to: out.appendingPathComponent(Self.slip), isKept: true)
        if !marks.isEmpty { try Self.write(Data(Export.markdown([.init(book: b, marks: marks, mayCopy: mayCopy(b))]).utf8), to: out.appendingPathComponent(Self.notes), isKept: true) }
        let spare = kept.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(out.lastPathComponent, isDirectory: true)
        // On the usual disks this takes no room; without it the removal still works
        let isSpare = keepsSpare && (try? Self.folder(spare.deletingLastPathComponent())) != nil && (try? FileManager.default.copyItem(at: out, to: spare)) != nil
        let gone = try trash.put(out)
        guard !Library.exists(out) else { throw Trouble("The book could not be put into the Trash. It is still here.") }
        try library.remove(b.id)
        try? search.remove(b.id)
        if let from { try? FileManager.default.removeItem(at: from.deletingLastPathComponent()) }
        for f in (try? FileManager.default.contentsOfDirectory(atPath: forms.path)) ?? [] where f.hasPrefix(b.sha) { unlink(forms.appendingPathComponent(f).path) }
        unlink(covers.appendingPathComponent(b.sha + ".jpg").path)
        turn.withLock { if opened?.sha == b.sha { opened = nil } }
        return isSpare ? spare : gone
    }
    /// A folder that came from the Trash.
    private func putBack(_ u: URL) throws -> Added {
        if ["epub", "ibooks"].contains(u.pathExtension.lowercased()), !Library.exists(u.appendingPathComponent(Self.slip)) { throw Trouble("This EPUB is a folder, as Apple Books keeps some of them, and not a file. Novrin Books reads only EPUB files.") }
        guard let raw = try? JSONDecoder().decode(Slip.self, from: Self.read(u.appendingPathComponent(Self.slip), most: 100 << 20)), raw.version == 1 else { throw Trouble("This folder is not a book from Novrin Books.") }
        let s = raw.sound
        guard !s.book.file.contains("/"), !s.book.file.hasPrefix(".") else { throw Trouble("The folder is damaged.") }
        let f = u.appendingPathComponent(s.book.file)
        // A link would lead out of the folder
        if (try? FileManager.default.attributesOfItem(atPath: f.path))?[.type] as? FileAttributeType == .typeSymbolicLink { throw Trouble("The folder is damaged.") }
        guard Library.exists(f) else {
            if let b = try library.book(sha: s.book.sha) { return .back(b, marks: try carry(s, into: b)) }
            throw Trouble("The file of the book is not in this folder. Its notes can be read in “Highlights and notes.md”. Add the book first, then this folder once more.")
        }
        return try add(Self.read(f), name: s.book.file, s)
    }
}
