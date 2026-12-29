#if DEBUG
import AppKit
import BooksCore
import SwiftUI

/// `NOVRIN_SELFTEST=<empty folder>` drives the real window through its own fields, buttons, menus and keys with invented books, and quits. Exit code 0 when everything was right.
/// `NOVRIN_PARTS=shelf,read,marks,look,aloud,odd,trash,crash` runs some of it. The windows are transparent, nothing is said aloud, and nothing outside the folder is read or touched.
@MainActor enum SelfTest {
    nonisolated static let folder = ProcessInfo.processInfo.environment["NOVRIN_SELFTEST"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    private static var bad = 0, checks = 0, started = Date.now, mayEnd = false

    static func runIfAsked(_ app: AppDelegate) -> Bool {
        guard let folder else { return false }
        if ProcessInfo.processInfo.environment["NOVRIN_CRASH"] != nil { crash(app); return true }
        started = .now
        // Not on the main thread: it also ends an app that hangs
        DispatchQueue.global().asyncAfter(deadline: .now() + 170) { print("BAD  done within 170 s"); fflush(stdout); _exit(1) }
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didUpdateNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { n in
                let w = n.object as? NSWindow
                MainActor.assumeIsolated { if let w, w.alphaValue > 0 { w.alphaValue = 0; w.ignoresMouseEvents = true } }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { say("the app quits when asked", mayEnd); sum() } }
        Task { await run(app, folder); say("the app ends by itself", false); sum() }
        return true
    }
    private static func sum() -> Never {
        print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong", String(format: "in %.1f s", Date.now.timeIntervalSince(started)))
        fflush(stdout)
        exit(bad == 0 ? 0 : 1)
    }
    private static var more: () -> String = { "" }
    private static func say(_ what: String, _ ok: Bool) { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what, String(format: "(%.1f)", Date.now.timeIntervalSince(started)), ok ? "" : more()); fflush(stdout) }
    @discardableResult private static func wait(_ check: () -> Bool) async -> Bool { await wait(6, check) }
    @discardableResult private static func wait(_ s: Double, _ check: () -> Bool) async -> Bool {
        let end = Date.now + s
        while Date.now < end { if check() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return check()
    }
    private static func expect(_ what: String, _ check: () -> Bool) async { await expect(what, 8, check) }
    private static func expect(_ what: String, _ s: Double, _ check: () -> Bool) async { say(what, await wait(s, check)) }

    // MARK: The window, as VoiceOver reads it

    private static func children(_ e: AnyObject) -> [AnyObject] { (e.accessibilityChildren?() ?? []).map { $0 as AnyObject } }
    private static func strings(_ e: AnyObject) -> [String] {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { n in
            let s = NSSelectorFromString(n)
            return e.responds(to: s) ? e.perform(s)?.takeUnretainedValue() as? String : nil
        }
    }
    private static func all(_ e: AnyObject) -> [AnyObject] { [e] + children(e).flatMap(all) }
    private static func shows(_ s: String, _ w: NSWindow) -> Bool { w.contentView.map { all($0).flatMap(strings).contains { $0.contains(s) } } ?? false }
    private static func control(_ name: String, _ w: NSWindow, prefix: Bool = false) -> AnyObject? {
        w.contentView.flatMap { all($0).first { let r = $0.accessibilityRole?() ?? nil; return (r == .button || r == .checkBox || r == .radioButton) && strings($0).contains { prefix ? $0.hasPrefix(name) : $0 == name } } }
    }
    private static func press(_ name: String, _ w: NSWindow, prefix: Bool = false) async {
        guard await wait(5, { control(name, w, prefix: prefix) != nil }) else { return say("there is “\(name)” to press", false) }
        // From the run loop, as a click comes
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { _ = control(name, w, prefix: prefix)?.accessibilityPerformPress?() } }
        try? await Task.sleep(for: .milliseconds(120))
    }
    private static func views<T: NSView>(_ v: NSView?, _ type: T.Type) -> [T] { v.map { [($0 as? T)].compactMap(\.self) + $0.subviews.flatMap { views($0, type) } } ?? [] }
    private static func top(_ w: NSWindow) -> NSWindow { w.attachedSheet ?? w }

    // MARK: Field and keys

    private static func event(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        // Built as the keyboard's own; it is not sent to the system
        let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        c.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
        return NSEvent(cgEvent: c)!
    }
    private static func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async {
        if NSApp.mainMenu?.performKeyEquivalent(with: event(code, flags)) != true { say("the menu has the key \(code)", false) }
        try? await Task.sleep(for: .milliseconds(100))
    }
    private static func type(_ text: String, _ w: NSWindow, in place: String = "") async {
        func find() -> NSTextField? { views(w.contentView, NSTextField.self).first { $0.isEditable && (place.isEmpty || ($0.placeholderAttributedString?.string ?? $0.placeholderString ?? "").contains(place)) } }
        guard await wait(5, { find() != nil }), let f = find() else { return say("there is a field “\(place)”", false) }
        w.makeFirstResponder(f)
        let e = f.currentEditor() as? NSTextView
        e?.selectAll(nil)
        if text.isEmpty { e?.delete(nil) }
        for c in text { e?.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)); try? await Task.sleep(for: .milliseconds(4)) }
        try? await Task.sleep(for: .milliseconds(200))
    }
    private static func choose(_ title: String, _ w: NSWindow) async {
        func find() -> (NSPopUpButton, Int)? { for p in views(w.contentView, NSPopUpButton.self) { p.menu?.update(); if let n = p.menu?.items.firstIndex(where: { $0.title == title }) { return (p, n) } }; return nil }
        guard await wait(4, { find() != nil }), let (p, n) = find() else { return say("a menu has “\(title)”", false) }
        p.menu?.performActionForItem(at: n)
        try? await Task.sleep(for: .milliseconds(120))
    }

    /// A key as the view in front gets it.
    private static func plain(_ code: UInt16, _ w: NSWindow, _ flags: NSEvent.ModifierFlags = []) async { w.firstResponder?.keyDown(with: event(code, flags)); try? await Task.sleep(for: .milliseconds(120)) }
    private static func isOn(_ name: String, _ w: NSWindow) -> Bool { control(name, w)?.isAccessibilityEnabled?() == true }

    // MARK: The parts

    /// A second app that is killed while it adds books and a note is being written.
    private static func crash(_ app: AppDelegate) {
        let m = app.model
        m.add([Demo.files])
        Task {
            while m.books.count < 5 { try? await Task.sleep(for: .milliseconds(3)) }
            if let k = try? m.keeper.library.marks(), k.isEmpty { var n = Mark(try! m.keeper.form(m.books[0]).part(0), 0, 20, colour: .yellow); n.book = m.books[0].id; n.note = "kept"; _ = try! m.keeper.library.add(n) }
            kill(getpid(), SIGKILL)
        }
    }
    private static func child(_ folder: URL, _ more: [String: String]) -> Process {
        let p = Process()
        p.executableURL = Bundle.main.executableURL
        p.environment = ProcessInfo.processInfo.environment.merging(["NOVRIN_SELFTEST": folder.path].merging(more) { $1 }) { $1 }
        p.standardOutput = FileHandle.nullDevice
        try! p.run()
        return p
    }
    private static func stamps(_ u: URL) -> [String] {
        ((FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil)?.allObjects ?? []) as! [URL]).map { x in var s = stat(); lstat(x.path, &s); return "\(x.lastPathComponent) \(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec)" }.sorted()
    }

    private static func run(_ app: AppDelegate, _ root: URL) async {
        let m = app.model, w = app.window, parts = ProcessInfo.processInfo.environment["NOVRIN_PARTS"].map { Set($0.split(separator: ",").map(String.init)) }
        func does(_ p: String) -> Bool { if parts?.contains(p) != false { print("—    \(p)"); return true } else { return false } }
        var opened: [String] = []
        m.hand = { u, _ in opened.append(u.isFileURL ? u.lastPathComponent : u.absoluteString) }
        say("nothing real is touched", m.keeper.place.path.hasPrefix(root.path) && Demo.files.path.hasPrefix(root.path))
        w.setFrameAutosaveName("")
        more = { "question “\(m.question)”, books \(m.books.count), shelf \(m.shelf.map(\.title)), sheet \(w.attachedSheet.map { all($0.contentView!).flatMap(strings).joined(separator: "|") } ?? "none"), messages \(m.messages), reader \(m.reader.map { "\($0.book.title) \($0.place) card \(String(describing: $0.card)) panel \(String(describing: $0.panel)) marks \($0.marks.count)" } ?? "none"), fields \(views(top(w).contentView, NSTextField.self).filter(\.isEditable).map { ($0.placeholderAttributedString?.string ?? $0.placeholderString ?? "-") + "=" + $0.stringValue })" }
        // SwiftUI fills its tree for VoiceOver only when asked; this is for this app alone
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1_240, height: 800))
        w.makeKeyAndOrderFront(nil)
        let before = stamps(Demo.files)
        func named(_ t: String) -> Book? { Demo.named(m, t) }
        func leaf() -> LeafView? { views(w.contentView, LeafView.self).first }
        func marks(_ b: Book) -> [Mark] { (try? m.keeper.library.marks(b.id)) ?? [] }
        func shelf() async { if m.reader != nil { await press("Back to the shelf", w) }; await wait { m.reader == nil } }
        func open(_ t: String) async {
            await shelf()
            m.section = .shelf; m.question = ""; m.filter = .all; m.order = .title
            guard let b = named(t) else { return say("there is “\(t)”", false) }
            m.open(b.id)
            await wait { m.opening == nil && m.reader?.book.id == b.id && m.reader?.leaves.isEmpty == false && leaf()?.reader === m.reader }
            try? await Task.sleep(for: .milliseconds(150))
        }
        /// The mouse over words, given to the page itself.
        func drag(_ s: String) async {
            guard let r = m.reader, let l = leaf(), let h = Search.inside(r.form, s, most: 1).first else { return say("“\(s)” is in the book", false) }
            r.jump(to: h.place)
            try? await Task.sleep(for: .milliseconds(120))
            let b = l.boxes(h.place.part, h.place.at, h.end)
            guard let a = b.first, let z = b.last else { return say("“\(s)” can be seen", false) }
            func mouse(_ k: NSEvent.EventType, _ q: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: k, location: l.convert(q, to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            let e = CGPoint(x: z.maxX - 1, y: z.midY)
            l.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: a.minX + 1, y: a.midY)))
            l.mouseDragged(with: mouse(.leftMouseDragged, e))
            l.mouseUp(with: mouse(.leftMouseUp, e))
            try? await Task.sleep(for: .milliseconds(120))
        }
        func link(_ name: String) async {
            func find() -> AnyObject? { leaf()?.accessibilityChildren()?.map { $0 as AnyObject }.first { strings($0).contains(name) && $0.accessibilityRole?() == .link } }
            guard await wait({ find() != nil }) else { return say("there is a link “\(name)”", false) }
            _ = find()?.accessibilityPerformPress?()
            try? await Task.sleep(for: .milliseconds(150))
        }

        // Always: the first start, and the books
        await expect("the first page asks for books") { control("Add Books", w) != nil }
        say("and nothing is there before", m.books.isEmpty)
        m.add([Demo.files])
        await expect("the good books are added", 60) { m.adding == nil && m.books.count == 15 }
        say("two are refused by name, with the reason", m.refused.count == 2 && m.refused.contains { $0.reason.contains("Adobe") })
        say("the files are only read", stamps(Demo.files) == before)

        if does("shelf") {
            await press("Show Why", w)
            await expect("the reasons are shown") { w.attachedSheet.map { shows("Torn.epub", $0) && shows("copy protection", $0) } == true }
            await press("Done", top(w))
            await expect("and put away") { w.attachedSheet == nil && m.refused.isEmpty }
            m.add([Demo.files.appendingPathComponent("Salt and Copper.epub")])
            await expect("a book that is there is not added twice") { m.adding == nil && m.books.count == 15 && m.messages.contains { $0.contains("already") } }
            m.messages = []
            await type("clean wick", w, in: "Titles")
            await expect("words in all books are found") { m.found.contains { $0.book == named("Notes on")!.id } && m.shelf.isEmpty && !m.isFinding }
            await press("Notes on Lamps", w, prefix: true)
            await expect("pressing one opens the book there", ) { m.reader?.book.title == "Notes on Lamps" && m.reader?.shown.map { c in (try? m.reader!.form.part(c.part).words(c.a, c.b))?.contains("clean") == true } == true }
            await shelf()
            await type("oldwater", w, in: "Titles")
            await expect("authors too") { m.shelf.count == 3 }
            await press("Clear the search", w)
            await expect("and all are back") { m.shelf.count == 15 && m.question.isEmpty }
            m.sheet = .info(named("Winter")!.id)
            await wait { w.attachedSheet != nil }
            await type("Winter Maps, Again", top(w))
            await press("Save", top(w))
            await expect("a title can be changed") { w.attachedSheet == nil && named("Winter")?.title == "Winter Maps, Again" }
            m.sheet = .tags([named("Winter")!.id, named("Salt")!.id])
            await wait { w.attachedSheet != nil }
            // Typed and never confirmed: “Done” takes it all the same
            await type("cold, sea", top(w), in: "New tag")
            await press("Done", top(w))
            await expect("tags are kept without Return") { named("Winter")?.tags.sorted() == ["cold", "sea"] && named("Salt")?.tags.sorted() == ["cold", "sea"] }
            m.sheet = .collection(nil, [named("Salt")!.id])
            await wait { w.attachedSheet != nil }
            await type("By the sea", top(w))
            await press("Make", top(w))
            await expect("a collection is made") { m.collections.map(\.name) == ["By the sea"] && m.collections[0].books == [named("Salt")!.id] }
            if let c = m.collections.first { m.filter = .collection(c.id); await expect("and shows its books") { m.shelf.map(\.title) == ["Salt and Copper"] } }
            m.filter = .all
            await key(19)
            await expect("⌘2 goes to the highlights") { m.section == .marks && shows("Highlights", w) }
            await key(20)
            await expect("⌘3 to reading") { m.section == .reading && shows("Reading", w) }
            await key(18)
            await expect("⌘1 back to the books") { m.section == .shelf }
        }

        if does("read") {
            await open("Clock")
            await expect("a page is shown") { m.reader?.leaves.isEmpty == false }
            say("the page is read by VoiceOver", shows("Chapter 1", w))
            guard let r = m.reader, let l = leaf() else { say("the book is open", false); sum() }
            await expect("the keys go to the page") { w.firstResponder === l }
            let first = r.place
            await plain(124, w); await plain(49, w); await plain(121, w)
            let there = r.place
            say("arrow, space and page key turn", there > first)
            await plain(123, w); await plain(116, w); await plain(49, w, .shift)
            say("and back again", r.place == first)
            await press("Next page", w)
            say("the arrow at the side turns too", r.place > first)
            await press("Contents", w)
            await press("Chapter 4", w)
            await expect("the contents lead to a chapter") { r.place.part == 3 }
            await press("Go Back", w)
            await expect("and there is a way back") { r.place.part == 0 }
            await press("Close the panel", w)
            await key(3)
            await type("lantern", w, in: "Words in this book")
            await expect("the book is searched") { r.panel == .search && !r.hits.isEmpty && !r.isFinding }
            await press("Close the panel", w)
            await plain(119, w)
            await expect("End goes to the end") { r.isAtEnd }
            say("a jump alone finishes no book", m.book(r.book.id)?.state != .finished)
            await plain(123, w); await plain(124, w)
            await shelf()
            await expect("a book read to its end is finished") { named("Clock")?.state == .finished }
            await open("Bread")
            await plain(124, w); await plain(124, w)
            let p = m.reader?.place
            await shelf(); await open("Bread")
            say("the place is found again", m.reader?.place == p && p != m.reader?.form.start)
            await shelf()
        }

        if does("marks") {
            await open("Orrin")
            guard let r = m.reader else { say("the book is open", false); sum() }
            let id = r.book
            await drag("counted the gulls aloud")
            await press("Highlight in green", w)
            await expect("words are marked") { marks(id).map(\.words) == ["counted the gulls aloud"] && marks(id)[0].colour == .green }
            await drag("old spoons")
            await press("Note", w)
            await expect("a note can be written") { r.panel == .marks && !views(w.contentView, NSTextView.self).filter { $0.isEditable && !$0.isFieldEditor }.isEmpty }
            if let t = views(w.contentView, NSTextView.self).first(where: { $0.isEditable && !$0.isFieldEditor }) { w.makeFirstResponder(t); for c in "A fine colour." { t.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
            // No “Done”: the book is closed over it
            await shelf()
            await expect("it is kept when the book closes over it") { marks(id).contains { $0.words == "old spoons" && $0.note == "A fine colour." } }
            await open("Orrin")
            await key(2)
            await expect("⌘D makes a bookmark") { marks(id).filter(\.isBookmark).count == 1 }
            await key(2)
            await expect("and takes it away") { marks(id).filter(\.isBookmark).isEmpty }
            m.reader?.panel = .marks
            await press("Remove", w)
            await expect("a highlight can be removed") { marks(id).count == 1 }
            await press("Undo", w)
            await expect("and brought back") { marks(id).count == 2 }
            m.reader?.panel = nil
            await key(14)
            let out = root.appendingPathComponent("out.md")
            await wait { w.attachedSheet != nil || NSApp.windows.contains { $0 is NSSavePanel && $0.isVisible } }
            for p in NSApp.windows.compactMap({ $0 as? NSSavePanel }) { p.cancel(nil) }
            try? await Task.sleep(for: .milliseconds(200))
            m.write([(m.book(id.id)!, marks(id))], true, to: out, m.keeper)
            await expect("they are written as Markdown") { (try? String(contentsOf: out, encoding: .utf8)).map { $0.contains("counted the gulls aloud") && $0.contains("A fine colour.") } == true }
            await shelf()
            await key(19)
            await expect("the page of all highlights has them") { shows("counted the gulls aloud", w) && shows("A fine colour.", w) }
            await type("spoons", w, in: "Search highlights")
            await expect("and finds among them") { !shows("counted the gulls aloud", w) && shows("old spoons", w) }
            await key(18)
        }

        if does("look") {
            await open("Orrin")
            guard let r = m.reader else { say("the book is open", false); sum() }
            let h = Search.inside(r.form, "three strokes", most: 1).first!
            r.jump(to: h.place)
            let p = r.place
            let size = m.look.size
            await key(24, [.command, .shift]); await key(24, [.command, .shift])
            await expect("⌘+ makes the letters larger, at the same place") { m.look.size > size && r.place == p }
            await key(29)
            for (k, v) in [("scrolling", true), ("pages", false)] { var l = m.look; l.scrolls = v; m.set(look: l); try? await Task.sleep(for: .milliseconds(250)); say("the place stays with \(k)", r.place == p && (leaf()?.boxes(p.part, h.place.at, h.end).first.map { leaf()!.visibleRect.intersects($0) } ?? false)) }
            for s in [NSSize(width: 860, height: 600), NSSize(width: 1_500, height: 900), NSSize(width: 1_240, height: 800)] { w.setContentSize(s); try? await Task.sleep(for: .milliseconds(250)); say("and in a window of \(Int(s.width))", r.place == p && (leaf()?.boxes(p.part, h.place.at, h.end).isEmpty == false)) }
            r.jump(to: r.form.start)
            await link("1")
            await expect("a footnote stands in place") { if case .note = r.card { true } else { false } }
            await plain(53, w)
            await expect("Esc puts it away") { r.card == nil }
            if let q = Search.inside(r.form, "example.org", most: 1).first { r.jump(to: q.place) }
            await link("example.org/lamps")
            await expect("a web link asks first") { if case .web = r.card { opened.isEmpty } else { false } }
            await press("Open in Browser", w)
            await expect("and opens only then") { opened == ["https://example.org/lamps"] }
            await shelf()
        }

        if does("aloud") {
            await open("Sparrow")
            await key(15)
            await expect("reading aloud begins") { Demo.voice.said.count == 1 && m.reader?.isAloud == true }
            for _ in 0..<5 { Demo.voice.finish(); try? await Task.sleep(for: .milliseconds(20)) }
            say("and goes on by itself", Demo.voice.said.count == 6)
            await shelf()
            Demo.voice.finish()
            say("it stops with the book", Demo.voice.said.count == 6)
        }

        if does("odd") {
            await open("港")
            say("vertical text runs from the right", m.reader?.isVertical == true)
            let a = m.reader?.place
            await plain(123, w)
            say("and turns to the left", m.reader?.place ?? .init(0, 0) > a!)
            await open("המנורה")
            say("Hebrew too", m.reader?.isRTL == true && m.reader?.isVertical == false)
            await open("Tide")
            await expect("a PDF shows its pages") { m.reader?.sheets.isEmpty == false }
            await plain(124, w)
            say("and turns them", m.reader?.place.part ?? 0 > 0)
            await key(24, [.command, .shift])
            await expect("and grows") { m.look.zoom > 1 }
            await key(29)
            await open("Long Walk")
            say("plain text opens", m.reader?.leaves.isEmpty == false)
            await shelf()
        }

        if does("trash") {
            let b = named("Engines")!, f = m.keeper.file(b)!
            var k = Mark(try! m.keeper.form(b).part(0), 0, 12, colour: .pink); k.book = b.id; k.note = "stay"; _ = try! m.keeper.library.add(k)
            m.refresh()
            m.sheet = .remove([b.id])
            await expect("removing says what goes") { w.attachedSheet.map { shows("1 highlight", $0) || shows("One highlight", $0) } == true }
            await press("Cancel", top(w))
            await expect("“Cancel” changes nothing") { w.attachedSheet == nil && m.books.count == 15 && FileManager.default.fileExists(atPath: f.path) }
            m.sheet = .remove([b.id])
            await wait { w.attachedSheet != nil }
            await press("Move to Trash", top(w))
            await expect("then it is in the Trash") { m.books.count == 14 && !FileManager.default.fileExists(atPath: f.path) && m.undo != nil }
            await press("Undo", w)
            await expect("and comes back with its notes", 20) { named("Engines").map { marks($0).map(\.note) == ["stay"] } == true && m.adding == nil }
        }

        if does("crash") {
            let u = root.appendingPathComponent("crash", isDirectory: true)
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            for n in 1...3 {
                let p = child(u, ["NOVRIN_CRASH": "\(n)"])
                await wait(40) { !p.isRunning }
                if p.isRunning { p.terminate() }
                let k = Keeper(place: u.appendingPathComponent("data"), program: readerProgram(), trash: Demo.Bin(folder: u.appendingPathComponent("bin")))
                do {
                    say("after crash \(n) the library is free", try k.claim())
                    try k.open()
                    let b = try k.library.books(), x = try k.library.marks()
                    say("after crash \(n) every book has its file, and the note is there", b.count >= 5 && b.allSatisfy { k.file($0) != nil } && x.map(\.note) == ["kept"])
                    if n == 3 { say("and nothing half is left", b.allSatisfy { (try? k.form($0)) != nil }) }
                } catch { say("after crash \(n) the library opens: \(error)", false) }
                k.stop()
            }
            let p = child(u, ["NOVRIN_CRASH": "9"]), q = child(root, [:])
            await wait(20) { !q.isRunning }
            say("a second app with the same library ends at once", !q.isRunning && q.terminationStatus == 0)
            if q.isRunning { q.terminate() }
            await wait(20) { !p.isRunning }
        }

        say("no message is left over", m.messages.isEmpty)
        say("the files that were added are untouched", stamps(Demo.files) == before)
        say("nothing went to the network or another app", opened.allSatisfy { $0 == "https://example.org/lamps" })
        mayEnd = true
        NSApp.terminate(nil)
        try? await Task.sleep(for: .seconds(3))
    }
}
#endif
