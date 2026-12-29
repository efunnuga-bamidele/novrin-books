import BooksCore
import NovrinUI
import SwiftUI

struct SheetView: View {
    let model: BooksModel, sheet: Sheet
    var body: some View {
        Group {
            switch sheet {
            case .info(let id): if let b = model.book(id) { InfoSheet(model: model, b: b) }
            case .tags(let ids): TagSheet(model: model, ids: ids)
            case .collection(let id, let ids): NameSheet(model: model, id: id, ids: ids)
            case .refused: RefusedSheet(model: model)
            case .remove(let ids): RemoveSheet(model: model, ids: ids)
            }
        }
        .padding(20).background(model.isLight ? Tone.paper : Color(hex: 0x16182A)).foregroundStyle(model.isLight ? Tone.ink : .white)
        .environment(\.skin, model.isLight ? .light : .dark).environment(\.colorScheme, model.isLight ? .light : .dark)
    }
}
private struct Title: View { let t: String; init(_ t: String) { self.t = t }; var body: some View { Text(verbatim: t).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) } }
private struct Ends: View {
    let model: BooksModel, go: String
    var isOff = false
    let run: () -> Void
    var body: some View { HStack { Spacer(); Button("Cancel") { model.sheet = nil }.modifier(PaneButton()).keyboardShortcut(.cancelAction); Button(go, action: run).buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(isOff) } }
}
private struct InfoSheet: View {
    let model: BooksModel, b: Book
    @State private var title = ""
    @State private var author = ""
    @State private var series = ""
    @State private var number = ""
    @State private var year = ""
    @State private var tags = ""
    @Environment(\.skin) private var skin
    private func field(_ name: String, _ t: Binding<String>, _ hint: String = "") -> some View {
        HStack { Text(verbatim: name).frame(width: 80, alignment: .trailing).foregroundStyle(skin.soft); TextField(name, text: t, prompt: Text(verbatim: hint)).textFieldStyle(.roundedBorder).labelsHidden().accessibilityLabel(name) }
    }
    static func number(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite && abs($0) < 1e6 ? $0 : nil } }
    static func tags(_ s: String) -> [String] { var out: [String] = []; for t in s.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !t.isEmpty && !out.contains(t) { out.append(String(t.prefix(100))) }; return out }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Title("About this book")
            field("Title", $title); field("Author", $author)
            HStack { field("Series", $series); TextField("Number", text: $number, prompt: Text("No.")).textFieldStyle(.roundedBorder).frame(width: 60).accessibilityLabel("Number in the series") }
            field("Year", $year); field("Tags", $tags, "a comma between two")
            Note("\(b.kind.name), \(count(b.length, "letter", "letters")), added \(b.added.formatted(date: .abbreviated, time: .omitted)). Only your shelf changes, never the file.")
            Ends(model: model, go: "Save", isOff: title.allSatisfy(\.isWhitespace) || (!number.allSatisfy(\.isWhitespace) && Self.number(number) == nil)) {
                model.act { l in
                    guard var n = try l.book(b.id) else { return }
                    n.title = title.trimmingCharacters(in: .whitespacesAndNewlines); n.author = author.trimmingCharacters(in: .whitespacesAndNewlines); n.series = series.trimmingCharacters(in: .whitespacesAndNewlines); n.number = Self.number(number); n.year = year.trimmingCharacters(in: .whitespacesAndNewlines); n.tags = Self.tags(tags)
                    try l.update(n)
                }
                model.sheet = nil
            }
        }
        .frame(width: 440).onAppear { (title, author, series, year) = (b.title, b.author, b.series, b.year); number = b.number.map { $0 == $0.rounded() && abs($0) < 1e9 ? "\(Int($0))" : "\($0)" } ?? ""; tags = b.tags.joined(separator: ", ") }
    }
}
private struct TagSheet: View {
    let model: BooksModel, ids: [Int64]
    @State private var text = ""
    @Environment(\.skin) private var skin
    private func change(_ body: @escaping (inout [String]) -> Void) { model.act { l in for id in ids { if var b = try l.book(id) { body(&b.tags); try l.update(b) } } } }
    private func add() { let t = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }; text = ""; if !t.isEmpty { change { b in for x in t where !b.contains(x) { b.append(x) } } } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Title("Tags of \(count(ids.count, "book", "books"))")
            HStack { TextField("New tag", text: $text, prompt: Text("New tag; a comma between two")).textFieldStyle(.roundedBorder).onSubmit(add).accessibilityLabel("New tag"); Button("Add", action: add).modifier(PaneButton()) }
            if !model.tags.isEmpty {
                ScrollView {
                    Wrap { ForEach(model.tags.prefix(300), id: \.self) { t in
                        let n = ids.reduce(0) { $0 + (model.book($1)?.tags.contains(t) == true ? 1 : 0) }, isAll = n == ids.count
                        Button { change { b in if isAll { b.removeAll { $0 == t } } else if !b.contains(t) { b.append(t) } } } label: { HStack(spacing: 4) { Image(systemName: isAll ? "checkmark" : n > 0 ? "minus" : "plus").font(.system(size: 9, weight: .bold)); Text(verbatim: t) }.font(.system(size: 12.5)).padding(.horizontal, 9).padding(.vertical, 4).background(isAll ? skin.accent(.indigo).opacity(0.35) : skin.faint, in: .capsule) }.buttonStyle(.plain).accessibilityLabel(t).accessibilityAddTraits(isAll ? .isSelected : [])
                    } }.frame(width: 400, alignment: .leading)
                }.frame(height: min(200, 40 + Double(model.tags.count) * 6))
            }
            HStack { Spacer(); Button("Done") { add(); model.sheet = nil }.buttonStyle(MainButton()).keyboardShortcut(.cancelAction) }
        }
        .frame(width: 400)
    }
}
private struct NameSheet: View {
    let model: BooksModel, id: Int64?, ids: [Int64]
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Title(id != nil ? "Rename the collection" : ids.isEmpty ? "New collection" : "New collection with \(count(ids.count, "book", "books"))")
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).accessibilityLabel("Name of the collection")
            Ends(model: model, go: id == nil ? "Make" : "Rename", isOff: name.allSatisfy(\.isWhitespace)) {
                let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
                if let id { model.act { try $0.rename(collection: id, n) } } else { var made: Int64?; if model.act({ made = try $0.makeCollection(n, ids) }), let made { model.filter = .collection(made); model.selection = [] } }
                model.sheet = nil
            }
        }
        .frame(width: 340).onAppear { name = model.collections.first { $0.id == id }?.name ?? "" }
    }
}
private struct RefusedSheet: View {
    let model: BooksModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Title("\(count(model.refused.count, "file was", "files were")) not added")
            ScrollView { LazyVStack(alignment: .leading, spacing: 12) { ForEach(model.refused) { r in VStack(alignment: .leading, spacing: 2) { Text(verbatim: r.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle); Note(r.reason) } } }.frame(width: 440, alignment: .leading) }.frame(height: min(320, 20 + Double(model.refused.count) * 58))
            Note("The files themselves were not changed.")
            HStack { Spacer(); Button("Done") { model.sheet = nil; model.refused = [] }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction) }
        }
        .frame(width: 440)
    }
}
private struct RemoveSheet: View {
    let model: BooksModel, ids: [Int64]
    var body: some View {
        let some = ids.compactMap(model.book), notes = some.reduce(0) { $0 + $1.marks }
        VStack(alignment: .leading, spacing: 14) {
            Title(some.count == 1 ? "Move “\(some[0].title)” to the Trash?" : "Move \(some.count) books to the Trash?")
            Text(verbatim: notes == 0 ? "You made no highlights or notes in \(some.count == 1 ? "it" : "them")." : "\(count(notes, "highlight, note or bookmark goes", "highlights, notes and bookmarks go")) with \(some.count == 1 ? "it" : "them").").font(.system(size: 14, weight: notes == 0 ? .regular : .semibold)).fixedSize(horizontal: false, vertical: true)
            Note("Each book goes into the Trash as a folder with its file and your notes. Until the Trash is emptied, drop that folder on the shelf and everything is back. The files you added from are not touched.")
            Ends(model: model, go: "Move to Trash", isOff: some.isEmpty) { model.remove(ids) }
        }
        .frame(width: 420)
    }
}
