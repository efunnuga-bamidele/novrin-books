import BooksCore
import NovrinUI
import SwiftUI

struct RootView: View {
    @Bindable var model: BooksModel
    @State private var width = 1_200.0
    private static let sections = Section.allCases.map { AppSection($0.rawValue, $0.title, emblem: $0.emblem, palette: $0.palette, atBottom: $0 == .settings) }
    var body: some View {
        ZStack {
            if let r = model.reader { ReaderPage(r: r).id(ObjectIdentifier(r)).ignoresSafeArea().overlay(alignment: .bottom) { VStack(spacing: 8) { notes }.frame(maxWidth: 640).padding(.bottom, 44) } } else {
                Shell(Self.sections, current: Binding { model.section.rawValue } set: { model.section = Section(rawValue: $0) ?? .shelf }, compact: width < 1_060) { id in
                    VStack(spacing: 10) {
                        if let p = model.problem { Banner(text: p) }
                        Group {
                            if let p = model.trouble { ProblemPage(model: model, problem: p) } else if model.isOpen {
                                switch Section(rawValue: id) ?? .shelf {
                                case .shelf: if model.books.isEmpty, model.adding == nil, model.refused.isEmpty, model.orphans.isEmpty { FirstPage(model: model) } else { ShelfPage(model: model) }
                                case .marks: MarksPage(model: model)
                                case .reading: ReadingPage(model: model)
                                case .settings: SettingsPage(model: model)
                                }
                            } else { Color.clear }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .overlay(alignment: .bottom) { VStack(spacing: 8) { notes }.padding(.bottom, 16) }
                }
            }
        }
        .environment(\.skin, model.isLight ? .light : .dark)
        .sheet(item: $model.sheet) { SheetView(model: model, sheet: $0) }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }
    @ViewBuilder private var notes: some View {
        ForEach(Array(model.messages.enumerated()), id: \.offset) { n, t in Banner(text: t) { if model.messages.indices.contains(n) { model.messages.remove(at: n) } } }
        if let u = model.undo {
            HStack(spacing: 14) {
                Text(verbatim: u.text).font(.system(size: 13, weight: .medium)).lineLimit(2)
                Spacer(minLength: 0)
                Button("Undo") { model.undo = nil; u.go() }.buttonStyle(.chip)
                Button("Dismiss") { model.undo = nil }.buttonStyle(.chip)
            }
            .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 10).background(Color(hex: 0x141C4A), in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tone.edge)).padding(.horizontal, 24).environment(\.colorScheme, .dark)
        }
    }
}
private struct FirstPage: View {
    let model: BooksModel
    @State private var isOver = false
    var body: some View {
        IntroPage(.app, title: "Your books, calmly", tagline: "Add books in EPUB, PDF, HTML, Markdown or plain text. They are copied; the originals stay as they are.", features: ["Pages or scrolling, in the size and font you like", "Highlights, notes and bookmarks that stay in place", "Search in all books at once", "Stays on this Mac: no network, no account"]) {
            GoButton("Add Books") { model.pick() }
        }
        .contentShape(.rect).dropDestination(for: URL.self) { u, _ in model.add(u); return true } isTargeted: { isOver = $0 }
        .overlay { if isOver { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.8), style: .init(lineWidth: 3, dash: [9, 7])).padding(12).allowsHitTesting(false) } }
    }
}
/// The library cannot be used. Nothing is overwritten here before the user decides.
private struct ProblemPage: View {
    let model: BooksModel, problem: LibraryProblem
    @State private var asksEmpty = false
    static func day(_ name: String) -> String { name.replacingOccurrences(of: "library ", with: "").replacingOccurrences(of: ".sqlite", with: "") }
    var body: some View {
        Scroll(title: "Your library cannot be opened", note: "The files of your books are not affected.") {
            Pane {
                switch problem {
                case .newer: Text("It was made by a newer version of Novrin Books. Nothing was changed. Please use the newer version.")
                case .unusable(let t): Text(verbatim: t); Note("Nothing was changed. Quit the app and open it again.")
                case .damaged(let copies):
                    Text("The file with your highlights, notes and collections is damaged or missing. Whatever you choose, the old file is kept beside the new one.").fixedSize(horizontal: false, vertical: true)
                    if let c = copies.first { Text(verbatim: "There is a sound safety copy from \(Self.day(c)). What you changed after it was made is missing in it.").fixedSize(horizontal: false, vertical: true) } else { Text("There is no safety copy that can be read.") }
                    HStack {
                        if let c = copies.first { Button("Use the Safety Copy") { model.replaceLibrary(c) }.buttonStyle(MainButton()) }
                        Button("Begin with an Empty Library…") { asksEmpty = true }.modifier(PaneButton())
                    }
                }
            }
        }
        .alert("Begin with an empty library?", isPresented: $asksEmpty) { Button("Begin Empty", role: .destructive) { model.replaceLibrary(nil) }; Button("Cancel", role: .cancel) {} } message: { Text("Highlights, notes and collections start from nothing. The old file and its safety copies are kept in the folder of the app, and your books can be put back on the shelf.") }
    }
}
