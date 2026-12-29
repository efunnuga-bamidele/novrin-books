import AppKit
import BooksCore
import NovrinKit
import NovrinUI
import SwiftUI

// Before anything of the app: this is the locked helper
if CommandLine.arguments.dropFirst().first == Reader.word { Reader.serve() }

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let call = Notification.Name("org.novrin.books.show")
    let model: BooksModel
    private var appearance: NSKeyValueObservation?
    private(set) lazy var window: NSWindow = {
        let w = AppWindow.make(title: "Novrin Books", content: RootView(model: model))
        // The Mac does not keep a picture of the window
        w.isRestorable = false
        return w
    }()

    override init() {
        var folder = AppFolder(app: "Novrin Books")
        var trash: any TrashCan = MacTrash()
        #if DEBUG
        // A debug build without a folder of its own never opens the real library
        if let own = Demo.folder { folder = own } else if ProcessInfo.processInfo.environment["NOVRIN_DATA"]?.isEmpty != false { print("A debug build needs NOVRIN_DATA, NOVRIN_DEMO, NOVRIN_SNAPSHOT or NOVRIN_SELFTEST."); exit(2) }
        trash = Demo.trash ?? trash
        #endif
        let keeper = Keeper(place: folder.url, program: readerProgram(), trash: trash)
        model = BooksModel(keeper: keeper)
        #if DEBUG
        Demo.prepare(model)
        #endif
        do {
            if try !keeper.claim() {
                DistributedNotificationCenter.default().postNotificationName(Self.call, object: folder.url.path, userInfo: nil, deliverImmediately: true)
                exit(0)
            }
            super.init()
            model.start()
        } catch {
            super.init()
            model.problem = "The folder of the app cannot be used: \(error.localizedDescription)"
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = menu()
        #if DEBUG
        if let look = ProcessInfo.processInfo.environment["NOVRIN_LOOK"] { NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        #endif
        appearance = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [model] app, _ in
            MainActor.assumeIsolated { model.isLight = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }
        }
        #if DEBUG
        if Snapshot.runIfAsked(self) || SelfTest.runIfAsked(self) { return }
        #endif
        DistributedNotificationCenter.default().addObserver(forName: Self.call, object: model.keeper.place.path, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.window.makeKeyAndOrderFront(nil); self?.window.orderFrontRegardless(); NSApp.activate() } }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    /// Files dropped on the icon, or opened with this app: added, and one alone is opened.
    func application(_ application: NSApplication, open urls: [URL]) { model.add(urls.filter(\.isFileURL), opens: true) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    /// A note that cannot be written keeps the app from quitting without a word.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { model.mayLeave() ? .terminateNow : .terminateCancel }
    func applicationDidResignActive(_ notification: Notification) { model.reader?.aside(true) }
    func applicationDidBecomeActive(_ notification: Notification) { model.reader?.aside(false) }
    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
        #if DEBUG
        Demo.cleanUp()
        #endif
    }

    private func menu() -> NSMenu {
        func holder(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let h = NSMenuItem(), m = NSMenu(title: title)
            items.forEach(m.addItem)
            h.submenu = m
            return h
        }
        let m = model
        func free(_ go: @escaping @MainActor () -> Void) -> @MainActor () -> Void { { [weak self] in if self?.window.attachedSheet == nil { go() } } }
        func book(_ go: @escaping @MainActor (ReaderModel) -> Void) -> @MainActor () -> Void { free { if let r = m.reader, r.large == nil { go(r) } } }
        func size(_ by: Double) -> @MainActor () -> Void { free {
            var l = m.look
            if m.reader?.isFixed == true { l.zoom = by == 0 ? 1 : min(Look.zooms.upperBound, max(Look.zooms.lowerBound, l.zoom + by * 0.25)) } else { l.size = by == 0 ? 18 : min(Look.sizes.upperBound, max(Look.sizes.lowerBound, l.size + by)) }
            m.set(look: l)
        } }
        func go(_ s: Section) -> @MainActor () -> Void { free { if m.reader != nil, !m.closeReader() { return }; m.section = s } }
        let file = holder("File", [
            ActionItem("Add Books…", key: "o", run: free { if m.reader != nil, !m.closeReader() { return }; m.pick() }), .separator(),
            ActionItem("Export Highlights and Notes…", key: "e", run: free { if let r = m.reader { r.flushNote(); m.export(r.marks, isMarkdown: true) } else { m.section = .marks } }),
        ])
        let reading = holder("Book", [
            ActionItem("Contents", key: "t", run: book { $0.panel = $0.panel == .contents ? nil : .contents }),
            ActionItem("Highlights and Notes", key: "h", [.command, .shift], run: book { $0.panel = $0.panel == .marks ? nil : .marks }),
            ActionItem("Add or Remove a Bookmark", key: "d", run: book { $0.toggleBookmark() }),
            ActionItem("Highlight the Selection", key: "y", run: book { $0.highlight(.yellow) }),
            ActionItem("Look Up the Selection", key: "l", run: book { $0.lookUp() }), .separator(),
            ActionItem("Next Page", key: "]", run: book { $0.next() }), ActionItem("Previous Page", key: "[", run: book { $0.previous() }),
            ActionItem("Go Back After a Jump", key: "b", run: book { $0.goBack() }), .separator(),
            ActionItem("Read Aloud or Stop", key: "r", run: book { $0.toggleAloud() }), .separator(),
            ActionItem("Back to the Shelf", key: "\u{1B}", [.command], run: book { _ in m.closeReader() }),
        ])
        let view = holder("View", Section.allCases.enumerated().map { n, s in ActionItem(s.title, key: s == .settings ? "," : "\(n + 1)", run: go(s)) } + [
            .separator(), ActionItem("Find", key: "f", run: free { if let r = m.reader { r.panel = .search } else { m.section = .shelf; m.wantsSearch += 1 } }), .separator(),
            ActionItem("Larger", key: "+", run: size(1)), ActionItem("Smaller", key: "-", run: size(-1)), ActionItem("Usual Size", key: "0", run: size(0)),
        ])
        return MainMenu.make(app: "Novrin Books", extra: [file, reading, view])
    }
}

IconExport.runIfAsked(emblem: .app, palette: .indigo)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()
