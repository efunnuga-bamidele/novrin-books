import BooksCore
import NovrinUI
import SwiftUI

/// Colours of what stands around the page, made from the paper.
private struct Tint {
    let p: Paper
    var back: Color { Color(nsColor: p.back) }
    var ink: Color { Color(nsColor: p.ink) }
    var soft: Color { Color(nsColor: p.ink).opacity(0.72) }
    var line: Color { Color(nsColor: p.ink).opacity(0.12) }
    var link: Color { Color(nsColor: p.link) }
    var card: Color { p.isDark ? Color(hex: 0x26263A) : Color(nsColor: p.back.blended(withFraction: 0.5, of: .white) ?? p.back) }
}
private struct TintKey: EnvironmentKey { static let defaultValue = Tint(p: .of(.light)) }
extension EnvironmentValues { fileprivate var tint: Tint { get { self[TintKey.self] } set { self[TintKey.self] = newValue } } }

/// The open book fills the whole window; around the page there is only what is needed.
struct ReaderPage: View {
    @Bindable var r: ReaderModel
    var body: some View {
        let t = Tint(p: .of(r.look.paper))
        VStack(spacing: 0) {
            TopBar(r: r)
            HStack(spacing: 0) {
                if let p = r.panel { SidePanel(r: r, panel: p).frame(width: 300); Rectangle().fill(t.line).frame(width: 1) }
                PageArea(r: r)
            }
            BottomBar(r: r)
        }
        .background(t.back)
        .overlay { if let l = r.large { LargePicture(r: r, name: l.name, alt: l.alt) } }
        .foregroundStyle(t.ink).tint(t.link)
        .environment(\.tint, t).environment(\.colorScheme, t.p.isDark ? .dark : .light)
        .accessibilityElement(children: .contain).accessibilityLabel(r.book.title)
    }
}

private struct BarButton: View {
    let name: String, symbol: String
    var isOn = false
    let action: () -> Void
    @State private var isOver = false
    @Environment(\.tint) private var t
    init(_ name: String, _ symbol: String, isOn: Bool = false, action: @escaping () -> Void) { (self.name, self.symbol, self.isOn, self.action) = (name, symbol, isOn, action) }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14.5, weight: .medium)).foregroundStyle(isOn ? t.link : t.soft).frame(width: 32, height: 28)
                .background(isOn ? t.link.opacity(0.14) : isOver ? t.line : .clear, in: .rect(cornerRadius: 7)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isOver = $0 }.help(name).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
/// Buttons on a card or panel of the reader.
private struct SoftButton: ButtonStyle {
    var isMain = false
    @Environment(\.tint) private var t
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12.5, weight: .semibold)).lineLimit(1).foregroundStyle(isMain ? .white : t.ink).padding(.horizontal, 12).frame(height: 28)
            .background(isMain ? AnyShapeStyle(Color(hex: 0x3554D1)) : AnyShapeStyle(t.ink.opacity(configuration.isPressed ? 0.2 : 0.09)), in: .rect(cornerRadius: 8)).opacity(enabled ? 1 : 0.4)
    }
}

private struct TopBar: View {
    @Bindable var r: ReaderModel
    @Environment(\.tint) private var t
    private func panel(_ p: Panel) { r.panel = r.panel == p ? nil : p }
    var body: some View {
        HStack(spacing: 4) {
            Button { r.model.closeReader() } label: { HStack(spacing: 5) { Image(systemName: "chevron.left"); Text("Books") }.font(.system(size: 13, weight: .semibold)).foregroundStyle(t.soft).padding(.horizontal, 8).frame(height: 28).contentShape(.rect) }
                .buttonStyle(.plain).help("Back to the shelf").accessibilityLabel("Back to the shelf")
            BarButton("Contents", "list.bullet", isOn: r.panel == .contents) { panel(.contents) }
            BarButton("Highlights and notes", "highlighter", isOn: r.panel == .marks) { panel(.marks) }
            BarButton("Search in this book", "magnifyingglass", isOn: r.panel == .search) { panel(.search) }
            if !r.back.isEmpty { Button { r.goBack() } label: { Label("Go Back", systemImage: "arrow.uturn.backward") }.buttonStyle(SoftButton()).help("Back to where you were before the jump") }
            Spacer(minLength: 12)
            BarButton(r.isAloud ? "Stop reading aloud" : "Read aloud", r.isAloud ? "stop.fill" : "speaker.wave.2", isOn: r.isAloud) { r.toggleAloud() }
            BarButton("Look of the page", "textformat.size", isOn: r.showsLook) { r.showsLook.toggle() }
                .popover(isPresented: $r.showsLook, arrowEdge: .bottom) { LookPanel(model: r.model, isFixed: r.isFixed, isVertical: r.isVertical).padding(18).frame(width: 340) }
            BarButton(r.here.isEmpty ? "Add a bookmark" : "Remove the bookmark", r.here.isEmpty ? "bookmark" : "bookmark.fill", isOn: !r.here.isEmpty) { r.toggleBookmark() }
        }
        .padding(.leading, 82).padding(.trailing, 14).frame(height: 46)
        .background { Text(verbatim: r.book.title).font(.system(size: 13, weight: .medium)).foregroundStyle(t.soft).lineLimit(1).frame(maxWidth: 360).accessibilityHidden(true) }
    }
}
private struct BottomBar: View {
    let r: ReaderModel
    @State private var pulled: Double?
    @Environment(\.tint) private var t
    var body: some View {
        HStack(spacing: 16) {
            Text(verbatim: r.chapter.map { r.form.head.contents[$0].title } ?? "").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Slider(value: Binding { pulled ?? r.done } set: { pulled = $0 }, in: 0...1) { isOn in if !isOn, let p = pulled { pulled = nil; r.go(to: p) } }
                .controlSize(.mini).frame(width: 260).accessibilityLabel("Place in the book").accessibilityValue("\(Int((r.done * 100).rounded())) percent")
            Text(verbatim: pulled.map { "\(Int(($0 * 100).rounded())) %" } ?? (r.isFixed ? "Page \(r.place.part + 1) of \(r.form.head.parts.count)" : "\(Int((r.done * 100).rounded())) %")).monospacedDigit().fixedSize()
            Text(verbatim: r.timeLeft).lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing).help(r.bookLeft)
        }
        .font(.system(size: 12)).foregroundStyle(t.soft).padding(.horizontal, 20).frame(height: 34)
    }
}
private struct PageArea: View {
    let r: ReaderModel
    @Environment(\.tint) private var t
    var body: some View {
        ZStack {
            LeafArea(reader: r)
            if r.isPaged {
                HStack {
                    turn(isLeft: true); Spacer(); turn(isLeft: false)
                }
            } else if r.isAtPartEnd, r.hasNext {
                VStack { Spacer(); Button { r.next() } label: { Label("Go On", systemImage: "arrow.down") }.buttonStyle(SoftButton()).padding(.bottom, 18) }
            }
            if let c = r.card { CardView(r: r, card: c) }
        }
        .clipped()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { r.resize($0) }
    }
    private func turn(isLeft: Bool) -> some View {
        let isNext = isLeft == r.isRTL, isOn = isNext ? r.hasNext : r.hasBefore
        return Button { isNext ? r.next() : r.previous() } label: { Image(systemName: isLeft ? "chevron.left" : "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(t.soft).frame(width: 30, height: 60).contentShape(.rect) }
            .buttonStyle(.plain).opacity(isOn ? 0.8 : 0).disabled(!isOn).accessibilityLabel(isNext ? "Next page" : "Previous page")
    }
}

// MARK: Cards over the page

private struct Swatches: View {
    let chosen: Colour?, pick: (Colour) -> Void
    @Environment(\.tint) private var t
    var body: some View {
        HStack(spacing: 7) {
            ForEach(Colour.allCases, id: \.self) { c in
                Button { pick(c) } label: { Circle().fill(Color(nsColor: c.paint)).frame(width: 20, height: 20).overlay(Circle().strokeBorder(t.ink.opacity(chosen == c ? 0.9 : 0.25), lineWidth: chosen == c ? 2 : 1)).contentShape(.circle) }
                    .buttonStyle(.plain).help(c.name).accessibilityLabel(chosen == nil ? "Highlight in \(c.name.lowercased())" : c.name).accessibilityAddTraits(chosen == c ? .isSelected : [])
            }
        }
    }
}
private struct CardView: View {
    let r: ReaderModel, card: Card
    @State private var size = CGSize.zero
    @Environment(\.tint) private var t
    var body: some View {
        GeometryReader { g in
            let b = card.box, below = b.maxY + 10 + size.height < g.size.height - 6
            // Beside the words, never over them, and always whole
            let y = below ? b.maxY + 10 : max(6, b.minY - 10 - size.height), x = min(max(8, b.midX - size.width / 2), max(8, g.size.width - size.width - 8))
            content.padding(12)
                .background(t.card, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.line)).shadow(color: .black.opacity(0.25), radius: 14, y: 5)
                .fixedSize(horizontal: true, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .offset(x: x, y: y).opacity(size == .zero ? 0 : 1)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("About the words")
    }
    @ViewBuilder private var content: some View {
        switch card {
        case .chosen:
            HStack(spacing: 10) {
                Swatches(chosen: nil) { r.highlight($0) }
                Button("Note") { if let m = r.highlight(.yellow) { r.write(noteOf: m); r.panel = .marks } }.buttonStyle(SoftButton())
                Button("Copy") { r.copy(); r.unchoose() }.buttonStyle(SoftButton()).disabled(!r.mayCopy).help(r.mayCopy ? "Copy the words" : "This book does not allow its text to be copied")
                Button("Look Up") { r.lookUp() }.buttonStyle(SoftButton())
                Button("Read Aloud") { r.toggleAloud() }.buttonStyle(SoftButton())
            }
        case .mark(let m, _):
            VStack(alignment: .leading, spacing: 10) {
                if !m.note.isEmpty { ScrollView { Text(verbatim: m.note).font(.system(size: 13.5)).textSelection(.enabled).frame(width: 300, alignment: .leading) }.frame(width: 300, height: min(180, 20 + Double(m.note.count) / 42 * 18 + Double(m.note.filter { $0 == "\n" }.count) * 18)) }
                HStack(spacing: 10) {
                    Swatches(chosen: m.colour) { r.recolour(m, $0) }
                    Button(m.note.isEmpty ? "Add a Note" : "Edit the Note") { r.write(noteOf: m); r.panel = .marks; r.card = nil }.buttonStyle(SoftButton())
                    Button("Remove") { r.remove(m) }.buttonStyle(SoftButton())
                }
            }
        case .note(let s, let to, _):
            VStack(alignment: .leading, spacing: 10) {
                ScrollView { Text(verbatim: s).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled).frame(width: 340, alignment: .leading) }.frame(width: 340, height: min(260, 24 + Double(s.count) / 46 * 21))
                HStack { Button("Go There") { r.jump(to: to) }.buttonStyle(SoftButton()); Spacer(); Button("Close") { r.card = nil }.buttonStyle(SoftButton()) }
            }
        case .word(let w, let s, _):
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: String(w.prefix(80))).font(.system(size: 15, weight: .semibold))
                ScrollView { Text(verbatim: String(s.prefix(6_000))).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled).frame(width: 360, alignment: .leading) }.frame(width: 360, height: min(240, 24 + Double(s.count) / 50 * 20))
                Button("Close") { r.unchoose() }.buttonStyle(SoftButton())
            }
        case .web(let u, _):
            VStack(alignment: .leading, spacing: 10) {
                Text("Open this address in your browser?").font(.system(size: 13.5, weight: .semibold))
                // All of it, with every unusual sign written out
                let all = ReaderModel.shown(u), box = Text(verbatim: all).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).frame(width: 340, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if all.count > 400 { ScrollView { box }.frame(width: 350, height: 150) } else { box }
                Text("Novrin Books itself never goes online.").font(.system(size: 12)).foregroundStyle(t.soft)
                HStack { Button("Open in Browser") { r.openWeb(u) }.buttonStyle(SoftButton(isMain: true)); Button("Cancel") { r.card = nil }.buttonStyle(SoftButton()) }
            }
        }
    }
}
private struct LargePicture: View {
    let r: ReaderModel, name: String, alt: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
            // Read so that it is drawn again when the picture has come
            let _ = r.strokes
            VStack(spacing: 12) {
                if let i = r.picture(name, side: 3_200) ?? r.picture(name) { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fit) } else if r.missing.contains("3200 " + name) { Text("This picture cannot be shown.") } else { ProgressView() }
                if !alt.isEmpty { Text(verbatim: alt).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, 50).padding(.horizontal, 40).foregroundStyle(.white)
        }
        .overlay(alignment: .topTrailing) { Button { r.enlarge(nil) } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 34, height: 34).background(.white.opacity(0.2), in: .circle) }.buttonStyle(.plain).padding(18).keyboardShortcut(.cancelAction).accessibilityLabel("Close the picture") }
        .contentShape(.rect).onTapGesture { r.enlarge(nil) }
    }
}

// MARK: The panel at the side

private struct SidePanel: View {
    let r: ReaderModel, panel: Panel
    var body: some View {
        switch panel { case .contents: ContentsPanel(r: r); case .marks: MarksPanel(r: r); case .search: SearchPanel(r: r) }
    }
}
private struct PanelHead: View {
    let title: String
    let close: () -> Void
    init(_ t: String, close: @escaping () -> Void) { (title, self.close) = (t, close) }
    var body: some View { HStack { Text(verbatim: title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader); Spacer(); BarButton("Close the panel", "xmark", action: close) }.padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 6) }
}
private struct ContentsPanel: View {
    let r: ReaderModel
    @Environment(\.tint) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Contents") { r.panel = nil }
            let all = r.form.head.contents, now = r.chapter
            if all.isEmpty { Text("This book has no table of contents.").font(.system(size: 13)).foregroundStyle(t.soft).padding(18) }
            ScrollViewReader { s in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(all.indices, id: \.self) { n in
                            Button { r.jump(to: all[n].place) } label: {
                                Text(verbatim: all[n].title).font(.system(size: 13, weight: n == now ? .semibold : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                                    .padding(.leading, 12 + 14 * Double(min(5, all[n].depth))).padding(.trailing, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(n == now ? t.link.opacity(0.14) : .clear, in: .rect(cornerRadius: 7)).contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(n == now ? .isSelected : []).id(n)
                        }
                        if !r.form.head.notices.isEmpty { Text(verbatim: r.form.head.notices.joined(separator: "\n")).font(.system(size: 12)).foregroundStyle(t.soft).padding(12) }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 16)
                }
                .onAppear { if let now { s.scrollTo(now, anchor: .center) } }
            }
        }
    }
}
private struct MarksPanel: View {
    let r: ReaderModel
    @Environment(\.tint) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Highlights and Notes") { if r.flushNote() { r.panel = nil } }
            if r.marks.isEmpty { Text("Select words on the page to highlight them or to write a note. The ribbon at the top right sets a bookmark.").font(.system(size: 13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true).padding(18) }
            ScrollViewReader { s in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(r.marks) { m in MarkRow(r: r, m: m).id(m.id) }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 16)
                }
                .onAppear { if let n = r.note { s.scrollTo(n.id, anchor: .center) } }
                .onChange(of: r.note?.id) { _, n in if let n { s.scrollTo(n, anchor: .center) } }
            }
            if !r.marks.isEmpty {
                HStack { Text(verbatim: count(r.marks.count, "entry", "entries")).font(.system(size: 12)).foregroundStyle(t.soft); Spacer()
                    Menu("Export") { Button("As Markdown…") { r.flushNote(); r.model.export(r.marks, isMarkdown: true) }; Button("As Text…") { r.flushNote(); r.model.export(r.marks, isMarkdown: false) } }.menuStyle(.borderlessButton).fixedSize()
                }.padding(.horizontal, 18).padding(.vertical, 8)
            }
        }
    }
}
private struct MarkRow: View {
    let r: ReaderModel, m: Mark
    @FocusState private var isTyping: Bool
    @Environment(\.tint) private var t
    var body: some View {
        let words = m.words.flat
        VStack(alignment: .leading, spacing: 6) {
            Button { if m.isFound { r.jump(to: m.place, show: m.end - m.start) } } label: {
                HStack(alignment: .top, spacing: 8) {
                    if let c = m.colour { RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: c.paint)).frame(width: 4) } else { Image(systemName: "bookmark.fill").font(.system(size: 11)).foregroundStyle(t.link).padding(.top, 2) }
                    VStack(alignment: .leading, spacing: 3) {
                        if !m.chapter.isEmpty { Text(verbatim: m.chapter).font(.system(size: 11)).foregroundStyle(t.soft).lineLimit(1) }
                        Text(verbatim: words.isEmpty ? "Page \(m.part &+ 1)" : words).font(.system(size: 13)).lineLimit(m.isBookmark ? 2 : 6).multilineTextAlignment(.leading)
                        if !m.isFound { Text("Its place could not be found again in this form of the book. Words and note are kept.").font(.system(size: 11.5)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("\(m.colour.map { "\($0.name) highlight" } ?? "Bookmark"): \(words.prefix(200))")
            if r.note?.id == m.id {
                TextEditor(text: Binding { r.note?.text ?? "" } set: { r.type($0) }).font(.system(size: 13)).scrollContentBackground(.hidden).padding(6).frame(height: 110).background(t.ink.opacity(0.06), in: .rect(cornerRadius: 8)).focused($isTyping).accessibilityLabel("Note")
                    .onAppear { isTyping = true }
                HStack { Spacer(); Button("Done") { r.flushNote() }.buttonStyle(SoftButton(isMain: true)) }
            } else {
                if !m.note.isEmpty { Text(verbatim: m.note).font(.system(size: 13)).italic().foregroundStyle(t.soft).lineLimit(12).fixedSize(horizontal: false, vertical: true).padding(.leading, 12) }
                HStack(spacing: 12) {
                    Button(m.note.isEmpty ? "Add a note" : "Edit the note") { r.write(noteOf: m) }
                    Button("Remove") { r.remove(m) }
                }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(t.link).padding(.leading, 12)
            }
        }
        .padding(10).background(t.ink.opacity(0.045), in: .rect(cornerRadius: 9))
    }
}
private struct SearchPanel: View {
    @Bindable var r: ReaderModel
    @FocusState private var isTyping: Bool
    @Environment(\.tint) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Search") { r.panel = nil }
            TextField("Search", text: $r.question, prompt: Text("Words in this book")).textFieldStyle(.roundedBorder).focused($isTyping).padding(.horizontal, 14).padding(.bottom, 8).accessibilityLabel("Words in this book")
            Text(verbatim: r.isFinding ? "Looking…" : r.question.isEmpty ? "" : r.hits.isEmpty ? "Not in this book." : r.hits.count >= 2_000 ? "The first 2,000 places" : count(r.hits.count, "place", "places")).font(.system(size: 12)).foregroundStyle(t.soft).padding(.horizontal, 18).padding(.bottom, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(r.hits) { h in
                        Button { r.jump(to: h.place, show: h.end - h.place.at) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                let c = r.chapterName(h.place)
                                if !c.isEmpty { Text(verbatim: c).font(.system(size: 11)).foregroundStyle(t.soft).lineLimit(1) }
                                Text(h.text).font(.system(size: 13)).lineLimit(3).multilineTextAlignment(.leading)
                            }
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
            }
        }
        .onAppear { isTyping = true }
    }
}
extension Hit {
    /// The line with the found words in bold.
    var text: AttributedString {
        let n = line as NSString, m = NSMutableAttributedString(string: line)
        for b in bold where b.upperBound <= n.length { m.addAttribute(.inlinePresentationIntent, value: InlinePresentationIntent.stronglyEmphasized.rawValue, range: NSRange(location: b.lowerBound, length: b.count)) }
        return (try? AttributedString(m, including: \.foundation)) ?? AttributedString(line)
    }
}

// MARK: The look

struct LookPanel: View {
    let model: BooksModel
    var isFixed = false, isVertical = false
    private func bind<T>(_ k: WritableKeyPath<Look, T>) -> Binding<T> { Binding { model.look[keyPath: k] } set: { var l = model.look; l[keyPath: k] = $0; model.set(look: l) } }
    private func step(_ name: String, _ k: WritableKeyPath<Look, Double>, _ r: ClosedRange<Double>, _ by: Double, _ text: String) -> some View {
        line(name) {
            HStack(spacing: 8) {
                Button { bind(k).wrappedValue = max(r.lowerBound, ((model.look[keyPath: k] - by) / by).rounded() * by) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }.accessibilityLabel("\(name): less").disabled(model.look[keyPath: k] <= r.lowerBound)
                Text(verbatim: text).monospacedDigit().frame(width: 52)
                Button { bind(k).wrappedValue = min(r.upperBound, ((model.look[keyPath: k] + by) / by).rounded() * by) } label: { Image(systemName: "plus").frame(width: 14, height: 14) }.accessibilityLabel("\(name): more").disabled(model.look[keyPath: k] >= r.upperBound)
            }
        }
    }
    private func line(_ name: String, @ViewBuilder _ c: () -> some View) -> some View { HStack { Text(verbatim: name); Spacer(minLength: 8); c() }.frame(minHeight: 26) }
    var body: some View {
        let l = model.look
        VStack(spacing: 10) {
            Picker("Paper", selection: bind(\.paper)) { ForEach(Look.Paper.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
            if !isFixed {
                line("Font") { Picker("Font", selection: bind(\.face)) { ForEach(Look.Face.allCases, id: \.self) { Text($0.name).tag($0) } }.labelsHidden().frame(width: 170) }
                step("Size", \.size, Look.sizes, 1, "\(Int(l.size))")
                step("Line spacing", \.spacing, Look.spacings, 0.05, String(format: "%.2f", l.spacing))
                step("Margins", \.margin, Look.margins, 0.1, "\(Int((l.margin * 100).rounded())) %")
                line("Straight right edge") { Toggle("Straight right edge", isOn: bind(\.justifies)).labelsHidden().toggleStyle(.switch).controlSize(.small) }
            } else { step("Zoom", \.zoom, Look.zooms, 0.25, "\(Int((l.zoom * 100).rounded())) %") }
            if isVertical { Note("Lines from top to bottom are always shown in pages.") } else {
                line("Move by") { Picker("Move by", selection: bind(\.scrolls)) { Text("Pages").tag(false); Text("Scrolling").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 170) }
                line("Columns") { Picker("Columns", selection: bind(\.columns)) { ForEach(Look.Columns.allCases, id: \.self) { Text($0.name).tag($0) } }.labelsHidden().frame(width: 170) }.disabled(l.scrolls)
            }
        }
        .font(.system(size: 13))
    }
}
