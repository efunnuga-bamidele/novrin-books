import Foundation

/// Finds out what a file is, and turns it into the reading form. Runs in the helper; the tests also call it directly.
public enum Convert {
    private static let others: [String: String] = [
        "mobi": "a Kindle book", "azw": "a Kindle book", "azw3": "a Kindle book", "kfx": "a Kindle book", "kf8": "a Kindle book", "prc": "a Kindle or Palm book", "pdb": "a Palm book",
        "fb2": "a FictionBook file", "fbz": "a FictionBook file", "cbz": "a comic (CBZ)", "cbr": "a comic (CBR)", "cb7": "a comic (CB7)", "djvu": "a DjVu file", "djv": "a DjVu file",
        "doc": "a Word document", "docx": "a Word document", "odt": "an OpenDocument text", "rtf": "an RTF document", "pages": "a Pages document", "lit": "a Microsoft Reader book", "lrf": "a Sony book", "chm": "a Windows help file", "ibooks": "an Apple Books textbook", "m4b": "an audio book", "aax": "an Audible book", "ps": "a PostScript file", "zip": "a ZIP file", "rar": "a RAR file", "7z": "a 7z file",
    ]
    /// The endings the window offers when picking.
    public static let endings = ["epub", "pdf", "txt", "text", "md", "markdown", "html", "htm", "xhtml"]

    static func kind(_ d: Data, name: String) throws(Trouble) -> BookKind {
        let end = (name as NSString).pathExtension.lowercased(), start = d.prefix(1_024)
        func no(_ what: String) -> Trouble { Trouble("This is \(what). Novrin Books reads EPUB, PDF, text, Markdown and HTML.") }
        guard !d.isEmpty else { throw Trouble("The file is empty.") }
        if end == "acsm" { throw Trouble("This is a ticket for a book with Adobe's copy protection, not the book itself. Novrin Books does not open such books.") }
        if end == "lcpl" { throw Trouble("This is a licence for a book with copy protection, not the book itself.") }
        if start.starts(with: [0x50, 0x4B, 3, 4]) {
            let z: Zip
            do { z = try Zip(d) } catch { if end == "epub" { throw error }; throw no(others[end] ?? "a ZIP file") }
            if z.find("META-INF/container.xml") != nil { return .epub }
            if z.names.contains(where: { $0.hasSuffix(".fb2") }) { throw no("a FictionBook file") }
            throw no(others[end] ?? (end == "epub" ? "a ZIP file without a book in it" : "a ZIP file"))
        }
        if start.range(of: Data("%PDF-".utf8)) != nil { return .pdf }
        if d.count > 68, d[60..<68] == Data("BOOKMOBI".utf8) { throw no("a Kindle book") }
        if start.starts(with: Data("AT&TFORM".utf8)) { throw no("a DjVu file") }
        if start.starts(with: Data("{\\rtf".utf8)) { throw no("an RTF document") }
        let isWideText = start.starts(with: [0xFF, 0xFE]) || start.starts(with: [0xFE, 0xFF])
        if !isWideText, d.prefix(65_536).contains(0) { throw no(others[end] ?? "a kind of file it does not know") }
        switch end {
        case "html", "htm", "xhtml": return .html
        case "md", "markdown": return .markdown
        case "txt", "text", "": return .text
        case "epub", "pdf": throw Trouble("The file is called “.\(end)” but is something else, or it is damaged.")
        default: throw no(others[end] ?? "a kind of file it does not know (“.\(end)”)")
        }
    }

    public static func form(_ d: Data, name: String) throws(Trouble) -> Data {
        guard d.count <= Limits.file else { throw Trouble("The file is larger than 500 MB. That is more than Novrin Books opens.") }
        var head: Head, parts: [PartData], cover: Data?
        switch try kind(d, name: name) {
        case .epub: (head, parts, cover) = try Epub.read(d, size: Pictures.size, cover: Pictures.cover)
        case .pdf: (head, parts, cover) = try Sheets.read(d)
        case .html: (head, parts) = try Plain.html(d)
        case .markdown: (head, parts) = try Plain.markdown(d)
        case .text: (head, parts) = try Plain.text(d)
        }
        if head.title.isEmpty { head.title = ((name as NSString).lastPathComponent as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ").tidy() }
        if head.title.isEmpty { head.title = "Untitled" }
        return try Form.write(head, parts, cover: cover)
    }
}
