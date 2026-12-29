import BooksCore
import NovrinUI
import SwiftUI
import UniformTypeIdentifiers

struct ShelfPage: View {
    @Bindable var model: BooksModel
    @FocusState private var isTyping: Bool
    @State private var isOver = false
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.7)).accessibilityHidden(true)
                    TextField("Search", text: $model.question, prompt: Text("Titles, authors and words in all books").foregroundStyle(.white.opacity(0.6))).textFieldStyle(.plain).focused($isTyping).accessibilityLabel("Search all books")
                    if !model.question.isEmpty { Button { model.question = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.7)) }.buttonStyle(.plain).accessibilityLabel("Clear the search") }
                }
                .font(.system(size: 14)).padding(.horizontal, 12).frame(height: 32).background(.white.opacity(0.13), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.16))).frame(maxWidth: 420)
                Spacer(minLength: 0)
                Menu { Picker("Sort", selection: $model.order) { ForEach(Order.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline) } label: { Label(model.order.name, systemImage: "arrow.up.arrow.down").font(.system(size: 13, weight: .semibold)) }
                    .menuStyle(.button).buttonStyle(.chip).fixedSize().accessibilityLabel("Sort by \(model.order.name)")
                Button { model.pick() } label: { Label("Add Books", systemImage: "plus") }.buttonStyle(MainButton())
            }
            .padding(.horizontal, 24).padding(.bottom, 12)
            Filters(model: model).padding(.bottom, 10)
            Busy(model: model)
            Grid(model: model)
        }
        .overlay { if isOver { RoundedRectangle(cornerRadius: 18).strokeBorder(palette.bright, style: .init(lineWidth: 3, dash: [9, 7])).padding(12).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { if !model.selection.isEmpty { SelectionBar(model: model).padding(.bottom, 18) } }
        .dropDestination(for: URL.self) { u, _ in model.add(u); return true } isTargeted: { isOver = $0 }
        .onChange(of: model.wantsSearch) { isTyping = true }
    }
}
/// What is shown: all, by state, collection, tag or series.
private struct Filters: View {
    let model: BooksModel
    private func chip(_ name: String, _ f: Shown, _ n: Int? = nil) -> some View {
        let on = model.filter == f
        return Button { model.filter = f } label: { HStack(spacing: 6) { Text(verbatim: name); if let n { Text(verbatim: n.formatted()).foregroundStyle(.white.opacity(0.72)) } }.font(.system(size: 13, weight: on ? .semibold : .medium)).padding(.horizontal, 12).frame(height: 28).background(.white.opacity(on ? 0.26 : 0), in: .capsule).contentShape(.capsule) }
            .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
    var body: some View {
        HStack(spacing: 4) {
            chip("All", .all, model.books.count)
            ForEach(Reading.allCases, id: \.self) { s in chip(s.name, .state(s), model.books.reduce(0) { $0 + ($1.state == s ? 1 : 0) }) }
            Divider().frame(height: 16).padding(.horizontal, 4)
            Menu {
                ForEach(model.collections) { c in Button("\(c.name) (\(c.books.count))") { model.filter = .collection(c.id) } }
                if !model.collections.isEmpty { Divider() }
                Button("New Collection…") { model.sheet = .collection(nil, []) }
                if case .collection(let id) = model.filter {
                    Button("Rename This Collection…") { model.sheet = .collection(id, []) }
                    Button("Remove This Collection") { let all = model.collections.first { $0.id == id }; if model.act({ try $0.remove(collection: id) }), let all { model.undo = .init(text: "The collection “\(all.name)” was removed. Its books are still here.") { model.act { _ = try $0.makeCollection(all.name, Array(all.books)) } } } }
                }
            } label: { label("Collections", { if case .collection(let id) = $0 { model.collections.first { $0.id == id }?.name } else { nil } }) }.accessibilityLabel("Collections")
            if !model.tags.isEmpty { Menu { ForEach(model.tags, id: \.self) { t in Button(t) { model.filter = .tag(t) } } } label: { label("Tags", { if case .tag(let t) = $0 { t } else { nil } }) }.accessibilityLabel("Tags") }
            if !model.series.isEmpty { Menu { ForEach(model.series, id: \.self) { t in Button(t) { model.filter = .series(t) } } } label: { label("Series", { if case .series(let t) = $0 { t } else { nil } }) }.accessibilityLabel("Series") }
            Spacer(minLength: 0)
        }
        .menuStyle(.button).buttonStyle(.plain).padding(.horizontal, 20)
    }
    private func label(_ name: String, _ now: (Shown) -> String?) -> some View {
        let n = now(model.filter)
        return HStack(spacing: 5) { Text(verbatim: n ?? name).lineLimit(1).frame(maxWidth: 180).fixedSize(); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }.font(.system(size: 13, weight: n == nil ? .medium : .semibold)).padding(.horizontal, 12).frame(height: 28).background(.white.opacity(n == nil ? 0 : 0.26), in: .capsule).contentShape(.capsule)
    }
}
/// What is going on, and what is left to decide.
private struct Busy: View {
    let model: BooksModel
    private func row(_ symbol: String?, _ t: String, @ViewBuilder _ b: () -> some View) -> some View {
        HStack(spacing: 12) { if let symbol { Image(systemName: symbol).accessibilityHidden(true) } else { ProgressView().controlSize(.small) }; Text(verbatim: t).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle).monospacedDigit(); Spacer(); b() }
            .padding(.horizontal, 14).frame(minHeight: 42).background(.black.opacity(0.22), in: .rect(cornerRadius: 11)).padding(.horizontal, 24).padding(.bottom, 8)
    }
    var body: some View {
        if let a = model.adding { row(nil, a.all > 1 ? "Adding book \(a.done + 1) of \(a.all): \(a.name)" : "Adding \(a.name)") { Button("Stop") { model.stopAdding() }.buttonStyle(.chip) } } else if model.indexing > 0 { row(nil, "Making \(count(model.indexing, "book", "books")) searchable") {} }
        if !model.refused.isEmpty { row("exclamationmark.triangle", "\(count(model.refused.count, "file was", "files were")) not added.") { Button("Show Why") { model.sheet = .refused }.buttonStyle(.chip); Button("Dismiss") { model.refused = [] }.buttonStyle(.chip) } }
        if !model.orphans.isEmpty, model.adding == nil { row("books.vertical", "\(count(model.orphans.count, "book is", "books are")) in the folder of the app but not on the shelf.") { Button("Put on the Shelf") { let o = model.orphans; model.orphans = []; model.add(o) }.buttonStyle(.chip) } }
    }
}
private struct Grid: View {
    let model: BooksModel
    var body: some View {
        SteadyScroll(most: .infinity) { width in
            let n = max(2, Int((width + 22) / 172))
            VStack(alignment: .leading, spacing: 20) {
                if model.shelf.isEmpty, model.found.isEmpty, !model.isFinding { Text(verbatim: model.question.isEmpty ? "No books here." : "No book has “\(model.question)” in its title, author or text.").font(.system(size: 15)).foregroundStyle(Tone.secondary).padding(.top, 60).frame(maxWidth: .infinity) }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed((width - 22 * Double(n - 1)) / Double(n)), spacing: 22, alignment: .top), count: n), alignment: .leading, spacing: 24) {
                    ForEach(model.shelf) { b in BookCell(model: model, b: b) }
                }
                if !model.question.isEmpty { InTexts(model: model) }
            }
            .padding(.top, 6).padding(.bottom, model.selection.isEmpty ? 0 : 60)
        }
    }
}
private struct InTexts: View {
    let model: BooksModel
    @Environment(\.skin) private var skin
    var body: some View {
        if model.isFinding { HStack { ProgressView().controlSize(.small); Text("Looking in the books…").font(.system(size: 13)) } }
        LazyVStack(spacing: 12) {
            ForEach(model.found) { f in
                if let b = model.book(f.book) {
                    Pane {
                        HStack(alignment: .top, spacing: 14) {
                            CoverView(model: model, b: b).frame(width: 46, height: 69)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: b.title + (b.author.isEmpty ? "" : " · " + b.author)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                ForEach(f.hits) { h in
                                    Button { model.open(b.id, at: h.place, length: h.end - h.place.at) } label: { Text(h.text).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).help("Open the book here").accessibilityLabel("\(b.title): \(h.line)")
                                }
                                if f.count > f.hits.count { Text(verbatim: "and more in this book").font(.system(size: 12)).foregroundStyle(skin.soft) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// The cover of the book, or one made from its title.
struct CoverView: View {
    let model: BooksModel, b: Book
    @State private var image: NSImage?
    private static let shades: [(UInt32, UInt32)] = [(0x2B3F8C, 0x141C4A), (0x8A3A2A, 0x43160F), (0x2C6B57, 0x10332A), (0x6B3D7C, 0x2E163A), (0x9A6A1E, 0x4A300A), (0x31607A, 0x122C3B), (0x7B2F4C, 0x391021), (0x4D5A2A, 0x232B10)]
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, shade = Self.shades[Int(b.sha.prefix(4), radix: 16).map { $0 % Self.shades.count } ?? 0]
            ZStack {
                if let i = image ?? model.cover(now: b) { Image(nsImage: i).resizable().aspectRatio(contentMode: .fill).frame(width: w, height: g.size.height) } else {
                    LinearGradient(colors: [Color(hex: shade.0), Color(hex: shade.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if w > 80 {
                        VStack(alignment: .leading, spacing: w * 0.05) {
                            Text(verbatim: b.title).font(.system(size: w * 0.115, weight: .semibold, design: .serif)).lineLimit(5).minimumScaleFactor(0.7)
                            Rectangle().fill(.white.opacity(0.5)).frame(width: w * 0.25, height: 1.5)
                            Text(verbatim: b.author).font(.system(size: w * 0.075, design: .serif)).lineLimit(2)
                            Spacer(minLength: 0)
                            Text(verbatim: b.kind.name).font(.system(size: w * 0.06, weight: .medium)).opacity(0.75)
                        }
                        .foregroundStyle(.white).padding(w * 0.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    HStack { Rectangle().fill(.black.opacity(0.22)).frame(width: max(2, w * 0.035)); Spacer() }
                }
            }
            .frame(width: w, height: g.size.height).clipShape(.rect(cornerRadius: max(3, w * 0.03)))
            .overlay(RoundedRectangle(cornerRadius: max(3, w * 0.03)).strokeBorder(.white.opacity(0.18)))
        }
        .accessibilityHidden(true)
        .task(id: "\(b.id) \(model.adding == nil)") { image = await model.cover(b) }
    }
}
private struct BookCell: View {
    let model: BooksModel, b: Book
    @State private var isOver = false
    private var state: String { switch b.state { case .new: "To read"; case .reading: "\(max(1, Int((b.done * 100).rounded()))) % read"; case .finished: "Finished" } }
    var body: some View {
        let isChosen = model.selection.contains(b.id)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) || !model.selection.isEmpty { toggle() } else { model.open(b.id) }
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    CoverView(model: model, b: b).aspectRatio(2 / 3, contentMode: .fit).shadow(color: .black.opacity(0.4), radius: isOver ? 12 : 7, y: isOver ? 8 : 4)
                        .overlay { if model.opening == b.id { ProgressView().controlSize(.large).padding(20).background(.black.opacity(0.5), in: .rect(cornerRadius: 14)) } }
                        .overlay { if isChosen { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 3).padding(-4) } }
                        .overlay(alignment: .topTrailing) { if isChosen { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.white, Color(hex: 0x3554D1)).padding(7) } }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: b.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        if !b.author.isEmpty { Text(verbatim: b.author).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(b.title)\(b.author.isEmpty ? "" : ", \(b.author)"), \(state)").accessibilityAddTraits(isChosen ? .isSelected : [])
            HStack(spacing: 6) {
                if b.state == .reading { Capsule().fill(.white.opacity(0.22)).frame(height: 4).overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white.opacity(0.9)).frame(width: max(4, g.size.width * b.done)) } }.accessibilityHidden(true) }
                Text(verbatim: state).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.75)).fixedSize()
                if b.state != .reading { Spacer(minLength: 0) }
                Menu { BookMenu(model: model, ids: isChosen ? Array(model.selection) : [b.id]) } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 24, height: 18).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(b.title)")
            }
        }
        .onHover { isOver = $0 }
        .contextMenu { BookMenu(model: model, ids: isChosen ? Array(model.selection) : [b.id]) }
    }
    private func toggle() { if model.selection.remove(b.id) == nil { model.selection.insert(b.id) } }
}
private struct BookMenu: View {
    let model: BooksModel, ids: [Int64]
    var body: some View {
        if ids.count == 1 { Button("Open") { model.open(ids[0]) }; Button("Title, Author and More…") { model.sheet = .info(ids[0]) }; Divider() }
        ForEach(Reading.allCases, id: \.self) { s in Button("Mark as \(s.name)") { model.set(ids, s) } }
        Divider()
        Menu("Add to Collection") { ForEach(model.collections) { c in Button(c.name) { model.set(ids, in: c.id, true) } }; Divider(); Button("New Collection…") { model.sheet = .collection(nil, ids) } }
        if case .collection(let c) = model.filter { Button("Take out of This Collection") { model.set(ids, in: c, false) } }
        Button("Tags…") { model.sheet = .tags(ids) }
        if ids.count == 1 { Button("Select") { model.selection = [ids[0]] }; Button("Show Its File in Finder") { if let b = model.book(ids[0]) { if let u = model.keeper.file(b) { model.hand(u, true) } else { model.messages.append("The copy of “\(b.title)” is missing. Add the same file again; your highlights and notes are still here.") } } } }
        Divider()
        Button("Move to Trash…") { model.sheet = .remove(ids) }
    }
}
private struct SelectionBar: View {
    let model: BooksModel
    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(count(model.selection.count, "book", "books")) selected").font(.system(size: 13, weight: .semibold))
            Button("All") { model.selection = Set(model.shelf.map(\.id)) }.buttonStyle(.chip)
            Menu("Do…") { BookMenu(model: model, ids: Array(model.selection)) }.menuStyle(.button).buttonStyle(.chip).fixedSize()
            Button("Done") { model.selection = [] }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(Color(hex: 0x141C4A), in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge)).shadow(color: .black.opacity(0.4), radius: 16, y: 6)
    }
}
