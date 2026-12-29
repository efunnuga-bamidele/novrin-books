import Foundation

/// Highlights and notes as a file for other programs.
public enum Export {
    public struct Item: Sendable {
        public let book: Book, marks: [Mark], mayCopy: Bool
        public init(book: Book, marks: [Mark], mayCopy: Bool) { (self.book, self.marks, self.mayCopy) = (book, marks, mayCopy) }
    }
    private static func date(_ d: Date) -> String { Library.day(d) }
    private static let kept = "(The book does not allow its text to be copied.)"

    public static func markdown(_ items: [Item]) -> String {
        /// So that a star in a book is not taken for emphasis.
        func safe(_ s: String) -> String {
            var out = ""
            for (n, c) in s.enumerated() { if "\\`*_[]<>#|~".contains(c) || (n == 0 && "-+>".contains(c)) { out += "\\" }; out.append(c) }
            return out
        }
        var out = ""
        for i in items {
            out += "# \(safe(i.book.title.flat))\n\n"
            if !i.book.author.isEmpty { out += "\(safe(i.book.author.flat))\n\n" }
            var chapter = ""
            for m in i.marks {
                if m.chapter != chapter { chapter = m.chapter; if !chapter.isEmpty { out += "## \(safe(chapter.flat))\n\n" } }
                if m.isBookmark { out += "Bookmark" + (i.mayCopy && !m.words.flat.isEmpty ? ": " + safe(m.words.flat) + " …" : "") + "\n\n" } else {
                    out += (i.mayCopy ? m.words.split(whereSeparator: \.isNewline).map { "> " + safe(String($0).flat) }.joined(separator: "\n>\n") : "> \(kept)") + "\n\n"
                }
                if !m.note.isEmpty { out += "**Note:** " + m.note.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { safe(String($0)) }.joined(separator: "  \n") + "\n\n" }
                out += "*\(m.colour.map { $0.name + ", " } ?? "")\(date(m.made))*\n\n"
            }
        }
        return out
    }
    public static func text(_ items: [Item]) -> String {
        var out = ""
        for i in items {
            let head = i.book.title.flat + (i.book.author.isEmpty ? "" : ", " + i.book.author.flat)
            out += head + "\n" + String(repeating: "=", count: min(70, head.count)) + "\n\n"
            var chapter = ""
            for m in i.marks {
                if m.chapter != chapter { chapter = m.chapter; if !chapter.isEmpty { out += chapter.flat + "\n" + String(repeating: "-", count: min(70, chapter.flat.count)) + "\n\n" } }
                if m.isBookmark { out += "Bookmark" + (i.mayCopy && !m.words.flat.isEmpty ? ": " + m.words.flat + " …" : "") + "\n" } else { out += (i.mayCopy ? "“" + m.words.split(whereSeparator: \.isNewline).map { String($0).flat }.joined(separator: "\n\n") + "”" : kept) + "\n" }
                if !m.note.isEmpty { out += "Note: " + m.note + "\n" }
                out += "\(m.colour.map { $0.name + ", " } ?? "")\(date(m.made))\n\n"
            }
        }
        return out
    }
}
