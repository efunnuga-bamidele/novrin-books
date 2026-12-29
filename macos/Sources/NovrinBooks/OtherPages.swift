import BooksCore
import NovrinUI
import SwiftUI

/// All highlights, notes and bookmarks of all books.
struct MarksPage: View {
    let model: BooksModel
    @State private var all: [Mark] = []
    @State private var words = ""
    @State private var colour: Colour?
    @State private var book: Int64?
    @State private var only = Only.all
    enum Only: String, CaseIterable { case all = "Everything", notes = "With a Note", marks = "Highlights", bookmarks = "Bookmarks" }
    @Environment(\.skin) private var skin
    private var some: [Mark] {
        all.filter { m in
            (book == nil || m.book == book) && (colour == nil || m.colour == colour) && (only == .all || (only == .notes ? !m.note.isEmpty : (only == .bookmarks) == m.isBookmark))
                && (words.isEmpty || [m.words, m.note, m.chapter].contains { $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil })
        }
    }
    var body: some View {
        let some = some, groups = Dictionary(grouping: some, by: \.book), books = model.books.filter { groups[$0.id] != nil }
        VStack(spacing: 12) {
            PageHead("Highlights and Notes", note: all.isEmpty ? "What you mark in your books comes together here." : "\(count(some.count, "entry", "entries")) in \(count(books.count, "book", "books")).").padding(.horizontal, 24)
            if !all.isEmpty {
                HStack(spacing: 10) {
                    TextField("Search", text: $words, prompt: Text("Search highlights and notes").foregroundStyle(.white.opacity(0.6))).textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 30).background(.white.opacity(0.13), in: .rect(cornerRadius: 9)).frame(maxWidth: 260).accessibilityLabel("Search highlights and notes")
                    Menu(only.rawValue) { ForEach(Only.allCases, id: \.self) { o in Button(o.rawValue) { only = o } } }.accessibilityLabel("Kind")
                    Menu(colour?.name ?? "All Colours") { Button("All Colours") { colour = nil }; ForEach(Colour.allCases, id: \.self) { c in Button(c.name) { colour = c } } }.accessibilityLabel("Colour")
                    Menu { Button("All Books") { book = nil }; ForEach(model.books.filter { $0.marks > 0 }) { b in Button(b.title) { book = b.id } } } label: { Text(verbatim: book.flatMap(model.book)?.title ?? "All Books").lineLimit(1).frame(maxWidth: 180) }.accessibilityLabel("Book")
                    Spacer(minLength: 0)
                    Menu("Export") { Button("As Markdown…") { model.export(some, isMarkdown: true) }; Button("As Text…") { model.export(some, isMarkdown: false) } }.disabled(some.isEmpty)
                }
                .menuStyle(.button).buttonStyle(.chip).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24)
            }
            SteadyScroll(most: 940) { _ in
                LazyVStack(spacing: 14) {
                    ForEach(books) { b in
                        Pane {
                            Text(verbatim: b.title + (b.author.isEmpty ? "" : " · " + b.author)).font(.system(size: 15, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                            ForEach(groups[b.id]!) { m in entry(b, m) }
                        }
                    }
                }
            }
        }
        .task(id: model.markCount) { let k = model.keeper; all = (try? await apart { try k.library.marks() }) ?? [] }
    }
    private func entry(_ b: Book, _ m: Mark) -> some View {
        Button { model.open(b.id, mark: m.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(m.colour.map { Color(nsColor: $0.paint) } ?? skin.faint).frame(width: 4)
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(verbatim: m.isBookmark ? "Bookmark" + (m.chapter.isEmpty ? "" : " · " + m.chapter) : m.chapter).lineLimit(1); Spacer(); Text(verbatim: m.made.formatted(date: .abbreviated, time: .omitted)) }.font(.system(size: 11.5)).foregroundStyle(skin.soft)
                    Text(verbatim: m.words.flat.isEmpty ? "Page \(m.part &+ 1)" : m.words.flat + (m.isBookmark ? " …" : "")).font(.system(size: 14, design: .serif)).lineLimit(m.isBookmark ? 1 : 12).multilineTextAlignment(.leading)
                    if !m.note.isEmpty { Text(verbatim: m.note).font(.system(size: 13)).foregroundStyle(skin.soft).multilineTextAlignment(.leading) }
                }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4).contentShape(.rect)
        }
        .buttonStyle(.plain).help("Open the book here")
    }
}

/// How much was read. No streaks, no reminders.
struct ReadingPage: View {
    let model: BooksModel
    @Environment(\.skin) private var skin
    @Environment(\.palette) private var palette
    private static func minutes(_ s: Double) -> String { let m = Int((s / 60).rounded()); return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min" }
    var body: some View {
        let known = Dictionary(uniqueKeysWithValues: model.days.map { ($0.day, $0.seconds) }), week = (0..<14).reversed().map { Date.now.addingTimeInterval(Double(-$0) * 86_400) }, most = max(1_200, week.map { known[Library.day($0)] ?? 0 }.max() ?? 0, Double(model.habits.goal ?? 0) * 60)
        let now = model.books.filter { $0.state == .reading }.sorted { ($0.opened ?? .distantPast) > ($1.opened ?? .distantPast) }.prefix(6), year = Calendar.current.component(.year, from: .now)
        let done = model.books.filter { $0.state == .finished && $0.finished.map { Calendar.current.component(.year, from: $0) == year } == true }
        Scroll(title: "Reading", note: "Time counts while you turn pages. It stays on this Mac.") {
            Pane(title: "Today") {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: Self.minutes(model.today)).font(.system(size: 34, weight: .light)).monospacedDigit()
                    if let g = model.habits.goal { Text(verbatim: model.today >= Double(g) * 60 ? "of \(g) minutes. Done for today." : "of \(g) minutes").font(.system(size: 14)).foregroundStyle(skin.soft) }
                    Spacer()
                }
                if let g = model.habits.goal { Capsule().fill(skin.faint).frame(height: 8).overlay(alignment: .leading) { GeometryReader { s in Capsule().fill(skin.accent(palette)).frame(width: s.size.width * min(1, model.today / (Double(g) * 60))) } }.accessibilityHidden(true) }
            }
            Pane(title: "The last two weeks") {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(week, id: \.self) { d in
                        let s = known[Library.day(d)] ?? 0
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 4).fill(s > 0 ? skin.accent(palette) : skin.faint).frame(height: max(3, 110 * s / most))
                            Text(verbatim: d.formatted(.dateTime.weekday(.narrow))).font(.system(size: 11)).foregroundStyle(skin.soft)
                        }
                        .frame(maxWidth: .infinity).help("\(d.formatted(date: .abbreviated, time: .omitted)): \(Self.minutes(s))")
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(d.formatted(date: .abbreviated, time: .omitted)): \(Self.minutes(s))")
                    }
                }
                .frame(height: 135, alignment: .bottom)
            }
            if !now.isEmpty {
                Pane(title: "You are reading") {
                    ForEach(now) { b in
                        Button { model.open(b.id) } label: {
                            HStack(spacing: 12) {
                                CoverView(model: model, b: b).frame(width: 34, height: 51)
                                VStack(alignment: .leading, spacing: 3) { Text(verbatim: b.title).font(.system(size: 14, weight: .semibold)).lineLimit(1); Text(verbatim: "\(Int((b.done * 100).rounded())) % read, \(ReaderModel.time(Int(Double(b.length) * (1 - b.done)), model.habits.pace)) left").font(.system(size: 12.5)).foregroundStyle(skin.soft) }
                                Spacer(); Image(systemName: "chevron.right").foregroundStyle(skin.soft)
                            }.contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }
            }
            Pane(title: "Finished this year") {
                if done.isEmpty { Note("Nothing yet, and that is fine.") } else { Text(verbatim: count(done.count, "book", "books")).font(.system(size: 22, weight: .light)); Note(done.map(\.title).joined(separator: ", ")) }
            }
        }
    }
}

struct SettingsPage: View {
    let model: BooksModel
    @State private var voices: [(id: String, name: String)] = []
    private func bind<T>(_ k: WritableKeyPath<Habits, T>) -> Binding<T> { Binding { model.habits[keyPath: k] } set: { var h = model.habits; h[keyPath: k] = $0; model.set(habits: h) } }
    var body: some View {
        Scroll(title: "Settings") {
            Pane(title: "Look of all books") { LookPanel(model: model) }
            Pane(title: "Reading aloud") {
                SettingLine(title: "Voice", note: "Voices come from macOS. More can be added in System Settings under Accessibility.") {
                    Picker("Voice", selection: bind(\.voice)) { Text("By the language of the book").tag(String?.none); ForEach(voices, id: \.id) { Text(verbatim: $0.name).tag(String?.some($0.id)) } }.labelsHidden().frame(width: 260)
                }
                SettingLine(title: "Speed") { Slider(value: bind(\.speed), in: 0.3...0.65).frame(width: 260).accessibilityLabel("Speed") }
            }
            Pane(title: "A goal, if you like one") {
                SettingLine(title: "Minutes a day", note: "Only shown on the page “Reading”. There are no reminders.") {
                    Picker("Minutes a day", selection: bind(\.goal)) { Text("No goal").tag(Int?.none); ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120], id: \.self) { Text(verbatim: "\($0) minutes").tag(Int?.some($0)) } }.labelsHidden().frame(width: 160)
                }
            }
            Pane(title: "Your library") {
                SettingLine(title: "Books and notes", note: "The app keeps its own copy of each book. A safety copy of your notes, tags and collections is made every day; the last seven are kept.") { Button("Show in Finder") { model.hand(model.keeper.place, true) }.modifier(PaneButton()) }
                Note("Novrin Books never goes online. A book cannot run anything or load anything.")
            }
        }
        .onAppear { voices = MacSpeaker.voices("") }
    }
}
