import AppKit
import BooksCore
import SwiftUI

/// What the shelf shows of all books.
enum Shown: Hashable {
    case all, state(Reading), collection(Int64), tag(String), series(String)
}
enum Order: String, CaseIterable, Identifiable {
    case recent, title, author, added, progress
    var id: String { rawValue }
    var name: String { switch self { case .recent: "Last Read"; case .title: "Title"; case .author: "Author"; case .added: "Newest First"; case .progress: "How Far Read" } }
}
enum Sheet: Identifiable, Equatable {
    case info(Int64), tags([Int64]), collection(Int64?, [Int64]), refused, remove([Int64])
    var id: String { "\(self)" }
}
struct Refusal: Identifiable, Equatable { let id = UUID(); let name: String, reason: String }

/// The shelf and everything around it. The open book has a model of its own.
@MainActor @Observable final class BooksModel {
    @ObservationIgnored let keeper: Keeper
    var isLight = false
    var section = Section.shelf
    /// The library cannot be used; or something else is in the way.
    var trouble: LibraryProblem?
    var problem: String?
    private(set) var isOpen = false
    var messages: [String] = []

    private(set) var books: [Book] = []
    private(set) var collections: [Collection] = []
    private(set) var shelf: [Book] = []
    private(set) var tags: [String] = []
    private(set) var series: [String] = []
    var filter = Shown.all { didSet { if filter != oldValue { arrange() } } }
    var order = Order.recent { didSet { if order != oldValue { arrange() } } }
    var question = "" { didSet { if question != oldValue { ask() } } }
    private(set) var found: [Found] = []
    private(set) var isFinding = false
    var selection: Set<Int64> = []
    var sheet: Sheet?
    var wantsSearch = 0

    private(set) var adding: (done: Int, all: Int, name: String)?
    private(set) var indexing = 0
    var refused: [Refusal] = []
    /// Copies in the folder of the app that no library knows.
    var orphans: [URL] = []
    /// What can be taken back with one click.
    struct Undo { let text: String; let go: @MainActor () -> Void }
    var undo: Undo?

    var reader: ReaderModel?
    private(set) var opening: Int64?
    private(set) var look = Look()
    private(set) var habits = Habits()
    private(set) var days: [Day] = []
    /// Goes up when a mark is made or changed anywhere.
    private(set) var markCount = 0

    /// Opens a web address or shows a file; the tests have one of their own.
    @ObservationIgnored var hand: @MainActor (URL, _ inFinder: Bool) -> Void = { u, f in if f { NSWorkspace.shared.activateFileViewerSelecting([u]) } else { NSWorkspace.shared.open(u) } }
    @ObservationIgnored var speaker: any Speaker = MacSpeaker()

    init(keeper: Keeper) { self.keeper = keeper }

    // MARK: Starting

    func start() {
        let k = keeper
        Task {
            do { try await apart { try k.open() }; opened() } catch let p as LibraryProblem { trouble = p } catch { problem = "The library cannot be opened: \(error.localizedDescription)" }
        }
    }
    func replaceLibrary(_ copy: String?) {
        let k = keeper
        Task {
            do { try await apart { try k.replaceLibrary(with: copy) }; trouble = nil; opened() } catch { messages.append(error.localizedDescription) }
        }
    }
    private func opened() {
        isOpen = true
        look = keeper.library.look
        habits = keeper.library.habits
        refresh()
        if !early.isEmpty { let e = early; early = []; add(e, opens: true) }
        let k = keeper
        Task {
            do { try await apart { try k.keepCopy(renews: false) } } catch { messages.append("Today’s safety copy of the library could not be made: \(error.localizedDescription)") }
            orphans = (try? await apart { k.orphans() }) ?? []
            await index()
        }
        guard days24 == nil else { return }
        // An app that stays open for days makes its copy too
        days24 = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1_800))
                guard let self else { return }
                do { try await apart { try k.keepCopy(renews: false) } } catch { if !isOver { messages.append("Today’s safety copy of the library could not be made: \(error.localizedDescription)") } }
            }
        }
    }
    @ObservationIgnored private var days24: Task<Void, Never>?
    @ObservationIgnored private var isOver = false
    /// Books whose text cannot be searched yet.
    private func index() async {
        let k = keeper
        guard let todo = try? await apart({ try k.unindexed() }), !todo.isEmpty else { return }
        indexing = todo.count
        for b in todo { _ = try? await apart { try k.index(b) }; indexing -= 1 }
        indexing = 0
        if !question.isEmpty { ask() }
    }
    func stop() { isOver = true; days24?.cancel(); reader?.close(); keeper.stop() }

    /// Does something with the library, says what went wrong, and looks at it again.
    @discardableResult func act(_ body: (Library) throws -> Void) -> Bool {
        var isGood = true
        do { try body(keeper.library) } catch { messages.append(error.localizedDescription); isGood = false }
        refresh()
        return isGood
    }
    func refresh() {
        guard isOpen else { return }
        do {
            books = try keeper.library.books()
            collections = try keeper.library.collections()
            days = try keeper.library.days(since: Library.day(.now.addingTimeInterval(-400 * 86_400)))
        } catch { messages.append("The library cannot be read: \(error.localizedDescription)") }
        tags = Set(books.flatMap(\.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        series = Set(books.map(\.series)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // What was shown may be gone
        switch filter {
        case .collection(let c) where !collections.contains { $0.id == c }: filter = .all
        case .tag(let t) where !tags.contains(t): filter = .all
        case .series(let s) where !series.contains(s): filter = .all
        default: break
        }
        selection.formIntersection(books.map(\.id))
        markCount += 1
        arrange()
    }
    func book(_ id: Int64) -> Book? { books.first { $0.id == id } }

    // MARK: The shelf

    private func arrange() {
        let members: Set<Int64>? = if case .collection(let c) = filter { collections.first { $0.id == c }?.books ?? [] } else { nil }
        let words = question.split(whereSeparator: \.isWhitespace).map(String.init)
        let some = books.filter { b in
            let isIn = switch filter {
            case .all: true
            case .state(let s): b.state == s
            case .collection: members!.contains(b.id)
            case .tag(let t): b.tags.contains(t)
            case .series(let s): b.series == s
            }
            guard isIn, !words.isEmpty else { return isIn }
            let all = "\(b.title)\n\(b.author)\n\(b.series)\n\(b.tags.joined(separator: "\n"))"
            return words.allSatisfy { all.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        // The names are made once, not at every comparison
        func sorted(_ key: (Book) -> String) -> [Book] { some.map { ($0, key($0)) }.sorted { let c = $0.1.localizedStandardCompare($1.1); return c == .orderedSame ? $0.0.id < $1.0.id : c == .orderedAscending }.map(\.0) }
        if case .series = filter { shelf = some.sorted { ($0.number ?? .infinity, $0.id) < ($1.number ?? .infinity, $1.id) }; return }
        shelf = switch order {
        case .title: sorted(\.sortTitle)
        case .author: sorted { "\($0.sortAuthor)\n\($0.series)\n\(String(format: "%08.2f", $0.number ?? 0))\n\($0.sortTitle)" }
        case .added: some.sorted { ($0.added, $0.id) > ($1.added, $1.id) }
        case .recent: some.sorted { ($0.opened ?? $0.added, $0.id) > ($1.opened ?? $1.added, $1.id) }
        case .progress: some.sorted { ($0.done, $0.id) > ($1.done, $1.id) }
        }
    }
    @ObservationIgnored private var asked = 0
    private func ask() {
        arrange()
        asked += 1
        let n = asked, q = Question(question), k = keeper
        guard !q.isEmpty, question.count > 1 else { found = []; isFinding = false; return }
        isFinding = true
        let over = Over()
        askedLast?.set()
        askedLast = over
        Task {
            // Not at every letter
            try? await Task.sleep(for: .milliseconds(250))
            guard n == asked else { return }
            let r = try? await apart { try k.find(q, isOver: { over.isSet }) }
            guard n == asked else { return }
            found = r ?? []
            isFinding = false
        }
    }
    @ObservationIgnored private var askedLast: Over?

    // MARK: Adding

    @ObservationIgnored private var queue: [URL] = []
    @ObservationIgnored private var isAdding = false
    @ObservationIgnored private var early: [URL] = []
    @ObservationIgnored private var opensNext = false
    func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.message = "Choose books, or folders with books. They are copied; the originals stay as they are."
        p.prompt = "Add"
        p.begin { [weak self] r in MainActor.assumeIsolated { if r == .OK { self?.add(p.urls) } } }
    }
    /// `opens`: a single book is opened when it is there.
    func add(_ urls: [URL], opens: Bool = false) {
        guard !urls.isEmpty else { return }
        // Files that came with the start wait until the library is open
        guard isOpen else { if trouble == nil, problem == nil { early += urls }; return }
        opensNext = opens && urls.count == 1
        Task {
            let all = (try? await apart { Keeper.gather(urls) }) ?? []
            if all.isEmpty { messages.append("There are no books of a kind Novrin Books reads in what you added."); return }
            queue += all
            if !isAdding { await work() } else if let a = adding { adding = (a.done, a.done + queue.count, a.name) }
        }
    }
    func stopAdding() { queue = []; keeper.stopAdding() }
    private func work() async {
        isAdding = true
        let k = keeper
        var done = 0, new = 0, there: [Book] = [], back = 0, last = Date.now, one: Int64?
        while !queue.isEmpty {
            let u = queue.removeFirst()
            adding = (done, done + 1 + queue.count, u.lastPathComponent)
            do {
                switch try await apart({ try k.add(u) }) {
                case .new(let b): new += 1; one = b.id; hasCover(b.id)
                case .there(let b): one = b.id; there.append(b)
                case .back(let b, _): back += 1; hasCover(b.id)
                }
            } catch is CancellationError { break } catch let e as NoHelper { queue = []; messages.append(e.localizedDescription) } catch { refused.append(Refusal(name: u.lastPathComponent, reason: error.localizedDescription)) }
            done += 1
            // A long list shows up as it grows
            if last.timeIntervalSinceNow < -1 { refresh(); last = .now }
        }
        adding = nil
        isAdding = false
        refresh()
        orphans = (try? await apart { k.orphans() }) ?? []
        if opensNext, done == 1, let one, reader == nil { opensNext = false; open(one); return }
        if new == 0, back == 0, there.count == 1 { messages.append("“\(there[0].title)” is on your shelf already.") } else if !there.isEmpty { messages.append("\(count(there.count, "book was", "books were")) on your shelf already.") }
    }

    // MARK: Covers

    @ObservationIgnored private let covers: NSCache<NSNumber, NSImage> = { let c = NSCache<NSNumber, NSImage>(); c.countLimit = 500; return c }()
    @ObservationIgnored private var bare: Set<Int64> = []
    private func hasCover(_ id: Int64) { bare.remove(id); covers.removeObject(forKey: id as NSNumber) }
    /// The cover, if it is there at once.
    func cover(now b: Book) -> NSImage? { covers.object(forKey: b.id as NSNumber) }
    func cover(_ b: Book) async -> NSImage? {
        if let i = covers.object(forKey: b.id as NSNumber) { return i }
        if bare.contains(b.id) { return nil }
        let k = keeper
        struct Box: @unchecked Sendable { let i: CGImage? }
        let r = try? await apart { () -> Box in
            guard let d = k.cover(b), let s = CGImageSourceCreateWithData(d as CFData, nil) else { return Box(i: nil) }
            return Box(i: CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 460] as CFDictionary))
        }
        guard let i = r?.i else { bare.insert(b.id); return nil }
        let n = NSImage(cgImage: i, size: .zero)
        covers.setObject(n, forKey: b.id as NSNumber)
        return n
    }

    // MARK: Changing books

    func set(_ ids: [Int64], _ s: Reading) {
        act { l in for id in ids { if var b = try l.book(id) { b.state = s; b.finished = s == .finished ? b.finished ?? .now : nil; try l.update(b) } } }
    }
    func set(_ ids: [Int64], in c: Int64, _ isIn: Bool) { act { try $0.set(ids, in: c, isIn) } }
    /// How many of a book's own notes go with it.
    func remove(_ ids: [Int64]) {
        sheet = nil
        let k = keeper, all = ids.compactMap(book).filter { !leaving.contains($0.id) && $0.id != opening && $0.id != reader?.book.id }
        leaving.formUnion(all.map(\.id))
        undo = nil
        Task {
            defer { leaving.subtract(all.map(\.id)) }
            try? await apart { k.forget() }
            var gone: [URL] = [], names: [String] = []
            for b in all {
                do { if let u = try await apart({ try k.remove(b, keepsSpare: true) }) { gone.append(u) }; names.append(b.title) } catch { messages.append("“\(b.title)” is still here: \(error.localizedDescription)") }
            }
            refresh()
            guard !gone.isEmpty else { return }
            undo = Undo(text: names.count == 1 ? "“\(names[0])” is in the Trash." : "\(names.count) books are in the Trash.") { [self] in add(gone) }
        }
    }

    // MARK: Look and habits

    func set(look l: Look) {
        guard l != look else { return }
        look = l
        do { try keeper.library.set(look: l) } catch { messages.append(error.localizedDescription) }
        reader?.arrange()
    }
    func set(habits h: Habits) {
        guard h != habits else { return }
        habits = h
        do { try keeper.library.set(habits: h) } catch { messages.append(error.localizedDescription) }
    }
    /// Seconds read today.
    var today: Double { days.last { $0.day == Library.day() }?.seconds ?? 0 }

    // MARK: The open book

    func open(_ id: Int64, at place: Place? = nil, length: Int = 0, mark: Int64? = nil) {
        guard isOpen, opening == nil, !leaving.contains(id), let b = book(id) else { return }
        if let r = reader, r.book.id == id { if let place { r.jump(to: place, show: length) }; return }
        if reader != nil, !closeReader() { return }
        opening = id
        let k = keeper
        Task {
            do {
                let (f, at, marks) = try await apart { () -> (Form, Mark?, [Mark]) in
                    let f = try k.form(b)
                    return (f, try k.library.reading(id).map { Anchor.find($0, in: f) }, try k.library.marks(id).map { Anchor.find($0, in: f) })
                }
                // A place that cannot be found again is at least about there
                let here = at.map { $0.isFound ? $0.place : f.place(Int(b.done * Double(f.length))) }
                let r = ReaderModel(self, b, f, at: here ?? f.start, marks: marks)
                opening = nil
                reader = r
                selection = []
                if let place { r.jump(to: place, show: length, isFirst: here == nil) } else if let m = r.marks.first(where: { $0.id == mark }) {
                    // Where the words are now, not where they once were
                    if m.isFound { r.jump(to: m.place, show: m.end - m.start, isFirst: here == nil) }
                    r.panel = .marks
                }
            } catch { opening = nil; messages.append("“\(b.title)” cannot be opened. \(error.localizedDescription)") }
        }
    }
    /// What to do with a note that cannot be written; the tests answer themselves.
    enum Stuck { case again, copy, stay }
    @ObservationIgnored var asksAboutNote: @MainActor (String) -> Stuck = { _ in
        let a = NSAlert()
        a.messageText = "Your note could not be saved"
        a.informativeText = "The disk may be full, or the library cannot be reached. The note is still here as long as this book stays open."
        for t in ["Try Again", "Copy the Note and Leave", "Stay Here"] { a.addButton(withTitle: t) }
        return switch a.runModal() { case .alertFirstButtonReturn: .again; case .alertSecondButtonReturn: .copy; default: .stay }
    }
    @ObservationIgnored var board = NSPasteboard.general
    /// False when a note could not be written and the user wants to stay with it.
    func mayLeave() -> Bool {
        guard let r = reader else { return true }
        while !r.flushNote() {
            let t = r.note?.text ?? ""
            switch asksAboutNote(t) {
            case .again: continue
            case .copy: board.clearContents(); board.setString(t, forType: .string); r.dropNote(); return true
            case .stay: r.panel = .marks; return false
            }
        }
        return true
    }
    @discardableResult func closeReader() -> Bool {
        guard mayLeave() else { return false }
        reader?.close(); reader = nil
        refresh()
        return true
    }
    /// Books on their way to the Trash; they are not opened, so that nothing new is marked in them.
    @ObservationIgnored private var leaving: Set<Int64> = []

    // MARK: Export

    func export(_ marks: [Mark], isMarkdown: Bool) {
        let k = keeper, all = Dictionary(grouping: marks, by: \.book), some = books.filter { all[$0.id] != nil }
        guard !some.isEmpty else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = (some.count == 1 ? "Highlights from \(some[0].title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").prefix(80))" : "Highlights") + (isMarkdown ? ".md" : ".txt")
        p.begin { r in MainActor.assumeIsolated { if r == .OK, let u = p.url { self.write(some.map { ($0, all[$0.id]!) }, isMarkdown, to: u, k) } } }
    }
    func write(_ some: [(Book, [Mark])], _ isMarkdown: Bool, to u: URL, _ k: Keeper) {
        Task {
            do {
                try await apart {
                    let items = some.map { Export.Item(book: $0.0, marks: $0.1, mayCopy: k.mayCopy($0.0)) }
                    try Data((isMarkdown ? Export.markdown(items) : Export.text(items)).utf8).write(to: u, options: .atomic)
                }
            } catch { messages.append("The file could not be written: \(error.localizedDescription)") }
        }
    }
}
/// Something nobody waits for any more.
final class Over: @unchecked Sendable {
    private let turn = NSLock()
    private var on = false
    var isSet: Bool { turn.withLock { on } }
    func set() { turn.withLock { on = true } }
}
extension Form {
    /// The first place with something in it.
    var start: Place { Place(head.parts.firstIndex { $0.length > 0 } ?? 0, 0) }
}
