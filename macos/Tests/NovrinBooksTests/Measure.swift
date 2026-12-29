import AppKit
import SwiftUI
import Testing
@testable import BooksCore
@testable import NovrinBooks

/// `NOVRIN_MEASURE=1 swift test --filter Measure` prints how long things take with many and with large books.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["NOVRIN_MEASURE"] != nil), .serialized) struct Measure {
    private func time<T>(_ what: String, _ body: () throws -> T) rethrows -> T { let a = Date.now, r = try body(); print(String(format: "measured %@: %.1f ms", what, Date.now.timeIntervalSince(a) * 1_000)); return r }
    private var memory: Double { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Double(i.phys_footprint) / 1_048_576 }

    @Test func manyBooks() async throws {
        let d = try await Desk(), dir = d.url.appendingPathComponent("in"), n = 2_000
        try time("making \(n) files") { for i in 0..<n { try Samples.simple(i, title: "Book \(i) of the \(["harbour", "lamp", "river"][i % 3])", author: "Author \(i % 170)", chapters: 6, paragraphs: 12, hasCover: i % 4 == 0).write(to: dir.appendingPathComponent("\(i).epub")) } }
        let a = Date.now
        d.m.add([dir])
        for _ in 0..<30_000 { if d.m.books.count == n, d.m.adding == nil { break }; try await Task.sleep(for: .milliseconds(20)) }
        print(String(format: "measured adding %d books: %.1f s, %.1f ms each", d.m.books.count, Date.now.timeIntervalSince(a), Date.now.timeIntervalSince(a) * 1_000 / Double(n)))
        #expect(d.m.books.count == n)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_240, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true
        let root = NSHostingView(rootView: RootView(model: d.m))
        time("the first picture of the shelf") { w.contentView = root; w.orderBack(nil); root.layoutSubtreeIfNeeded(); root.displayIfNeeded() }
        func scrolls(_ v: NSView) -> [NSScrollView] { [(v as? NSScrollView)].compactMap(\.self) + v.subviews.flatMap(scrolls) }
        if let s = scrolls(root).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let doc = s.documentView {
            var worst = 0.0
            for k in 0..<60 { let a = Date.now; s.contentView.scroll(to: NSPoint(x: 0, y: doc.frame.height * Double(k % 20) / 20)); s.reflectScrolledClipView(s.contentView); root.layoutSubtreeIfNeeded(); root.displayIfNeeded(); worst = max(worst, Date.now.timeIntervalSince(a)); try await Task.sleep(for: .milliseconds(5)) }
            print(String(format: "measured jumping about in a shelf %.0f high: at most %.1f ms", doc.frame.height, worst * 1_000))
        }
        w.close()
        time("reading the shelf again") { d.m.refresh() }
        time("sorting by author") { d.m.order = .author }
        time("sorting by title") { d.m.order = .title }
        let l = d.m.keeper.library
        let some = try d.m.keeper.form(d.m.books[0]).part(0)
        try time("5,000 highlights written") { for i in 0..<5_000 { var m = Mark(some, 4, 18, colour: .yellow); m.book = d.m.books[i % n].id; _ = try l.add(m) } }
        time("reading the shelf with them") { d.m.refresh() }
        _ = try time("all highlights read") { try l.marks() }
        for q in ["lantern", "the lamp", "qqqq", "harbour window"] { let f = try time("searching all books for “\(q)”") { try d.m.keeper.find(Question(q)) }; print("measured   found in \(f.count) books") }
        try time("a safety copy") { try d.m.keeper.keepCopy(renews: true) }
        print(String(format: "measured memory: %.0f MB", memory))
    }
    @Test func aLargeBook() async throws {
        let d = try await Desk(), a = Date.now, b = try await d.add("large.txt", Samples.long(5_000_000))
        print(String(format: "measured adding 5 MB of text: %.0f ms, %d parts", Date.now.timeIntervalSince(a) * 1_000, try d.m.keeper.form(b).head.parts.count))
        let o = Date.now, r = try await d.open(b)
        print(String(format: "measured opening it: %.0f ms", Date.now.timeIntervalSince(o) * 1_000))
        let far = Place(r.form.head.parts.count / 2, 5_000)
        time("a jump to the middle") { r.jump(to: far); d.leaf.update() }
        time("the next page") { r.next(); d.leaf.update() }
        time("a larger letter") { d.look { $0.size = 24 } }
        time("scrolling instead of pages") { d.look { $0.scrolls = true } }
        time("and back") { d.look { $0.scrolls = false } }
        let f = time("searching the whole book") { Search.inside(r.form, "lantern") }
        print("measured   \(f.count) places")
        // The same as one single part, without chapters
        let c = try await d.add("solid.txt", Samples.long(5_000_000, hasChapters: false)), s = try await d.open(c)
        print("measured without chapters: \(s.form.head.parts.count) parts, longest \(s.form.head.parts.map(\.length).max()!) letters")
        time("a jump to its middle") { s.jump(to: Place(s.form.head.parts.count / 2, 9_000)); d.leaf.update() }
        print(String(format: "measured memory: %.0f MB", memory))
    }
}
