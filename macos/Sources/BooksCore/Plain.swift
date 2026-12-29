import Foundation

/// HTML, Markdown and plain text. Pictures beside such a file are not fetched.
enum Plain {
    static func html(_ d: Data) throws(Trouble) -> (Head, [PartData]) {
        let t = try Letters.read(d, isMarkup: true), b = Builder()
        for s in Node.styles(t) where s.utf8.count <= Limits.styles { b.sheet.add(s) }
        b.begin("")
        let isX = t.prefix(400).contains("<?xml") || t.prefix(1_000).contains("http://www.w3.org/1999/xhtml")
        try b.read(t, isXML: isX)
        try b.end()
        return try done(b, .html, b.title)
    }
    private static func done(_ b: Builder, _ kind: BookKind, _ title: String) throws(Trouble) -> (Head, [PartData]) {
        guard b.letters > 0 else { throw Trouble("There is no text in the file.") }
        b.finish { _, h in
            guard h.hasPrefix("#") else { return nil }
            let k = b.file + "#" + (h.dropFirst().removingPercentEncoding ?? String(h.dropFirst()))
            return b.anchors[k] != nil ? k : nil
        }
        var h = Head(kind: kind)
        h.title = title.tidy()
        h.isRTL = b.isRTL; h.isVertical = b.isVertical
        if h.isVertical { h.isRTL = true }
        h.contents = b.headings.map { Entry(title: $0.title, depth: $0.depth, place: b.real($0.place)) }
        return (h, b.parts)
    }

    // MARK: Plain text

    /// Joins lines that were only broken to fit a screen, and takes short lines like "Chapter 3" as headings.
    static func text(_ d: Data) throws(Trouble) -> (Head, [PartData]) {
        let t = try Letters.read(d, isMarkup: false), b = Builder()
        b.begin("")
        let lines = t.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var full = 0, used = 0, gaps = 0
        for l in lines.prefix(5_000) { let n = l.utf8.count; if n == 0 { gaps += 1 } else { used += 1; if (55...85).contains(n) { full += 1 } } }
        let isWrapped = used > 5 && gaps > 0 && Double(full) > Double(used) * 0.5
        var held: [Substring] = []
        func put() throws(Trouble) {
            guard !held.isEmpty else { return }
            let isHead = held.count == 1 && isHeading(held[0])
            try b.open(isHead ? "h2" : "p", [:], isEmpty: false)
            for l in held { try b.text(String(l)); try b.text(" ") }
            try b.close(isHead ? "h2" : "p")
            held = []
        }
        for l in lines {
            if l.allSatisfy(\.isWhitespace) { try put(); continue }
            if !isWrapped { try put() }
            held.append(l)
        }
        try put()
        try b.end()
        return try done(b, .text, "")
    }
    private static let words: Set<String> = ["chapter", "part", "book", "prologue", "epilogue", "preface", "introduction", "foreword", "afterword", "kapitel", "teil", "vorwort", "nachwort", "chapitre", "partie", "capítulo", "capitulo", "capitolo", "hoofdstuk"]
    private static func isHeading(_ l: Substring) -> Bool {
        guard l.utf8.count <= 80 else { return false }
        let w = l.split(whereSeparator: { $0.isWhitespace || ".:".contains($0) })
        guard let f = w.first?.lowercased(), words.contains(f) else { return false }
        if w.count == 1 { return true }
        // "Part of me knew" is no heading, "Part 2" and "Chapter IV: Rain" are
        let n = w[1].lowercased()
        return n.allSatisfy(\.isNumber) || n.allSatisfy { "ivxlc".contains($0) } || ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"].contains(n) && !l.hasSuffix(".")
    }

    // MARK: Markdown

    /// Headings, paragraphs, lists, quotes, code, rules, emphasis, links, notes. HTML inside is shown as it is written.
    static func markdown(_ d: Data) throws(Trouble) -> (Head, [PartData]) {
        let t = try Letters.read(d, isMarkup: false), b = Builder()
        b.begin("")
        var lines = t.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...], title = ""
        // A head of settings, as many programs write it
        if lines.first == "---", let e = lines.dropFirst().prefix(100).firstIndex(where: { $0 == "---" || $0 == "..." }) {
            for l in lines[1..<e] where l.lowercased().hasPrefix("title:") { title = l.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            lines = lines[(e + 1)...]
        }
        var para: [Substring] = [], lists: [(indent: Int, tag: String)] = [], quotes = 0, notes: [(String, String)] = [], used: [String: Int] = [:]
        func flush() throws(Trouble) {
            guard !para.isEmpty else { return }
            try b.open("p", [:], isEmpty: false)
            for (n, l) in para.enumerated() {
                let hard = l.hasSuffix("  ") || l.hasSuffix("\\")
                try inline(l.hasSuffix("\\") ? l.dropLast() : l, b)
                if n + 1 < para.count { if hard { try b.open("br", [:], isEmpty: true) } else { try b.text(" ") } }
            }
            try b.close("p")
            para = []
        }
        func leaveLists(_ to: Int) throws(Trouble) { while let l = lists.last, l.indent >= to { try b.close("li"); try b.close(l.tag); lists.removeLast() } }
        func setQuotes(_ n: Int) throws(Trouble) { while quotes > n { try b.close("blockquote"); quotes -= 1 }; while quotes < n { try b.open("blockquote", [:], isEmpty: false); quotes += 1 } }
        var k = lines.startIndex, wasBlank = true
        while k < lines.endIndex {
            var l = lines[k]
            k += 1
            if let f = ["```", "~~~"].first(where: { l.drop(while: { $0 == " " }).hasPrefix($0) }) {
                try flush()
                try b.open("pre", [:], isEmpty: false)
                while k < lines.endIndex, !lines[k].drop(while: { $0 == " " }).hasPrefix(f) { try b.text(String(lines[k]) + "\n"); k += 1 }
                k = min(k + 1, lines.endIndex)
                try b.close("pre")
                continue
            }
            // Quotes
            var q = 0
            while q < 8 { let s = l.drop { $0 == " " }; if s.hasPrefix(">") { q += 1; l = s.dropFirst(); if l.first == " " { l = l.dropFirst() } } else { break } }
            if q != quotes, q > 0 || wasBlank || quotes == 0 { try flush(); try leaveLists(0); try setQuotes(q) }
            if l.allSatisfy(\.isWhitespace) { try flush(); wasBlank = true; continue }
            let indent = l.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }, s = l.drop { $0 == " " || $0 == "\t" }
            // Headings
            let h = s.prefix { $0 == "#" }.count
            if (1...6).contains(h), s.dropFirst(h).first.map({ $0 == " " || $0 == "\t" }) ?? true {
                try flush(); try leaveLists(0)
                var body = s.dropFirst(h).trimmingCharacters(in: .whitespaces)[...]
                while body.hasSuffix("#") { body = body.dropLast() }
                try heading(h, body)
                wasBlank = true
                continue
            }
            if !para.isEmpty, para.count == 1, s.count >= 2, s.allSatisfy({ $0 == "=" }) || s.allSatisfy({ $0 == "-" }) { let p = para[0]; para = []; try heading(s.first == "=" ? 1 : 2, p); wasBlank = true; continue }
            let bare = s.filter { !$0.isWhitespace }
            if bare.count >= 3, let c = bare.first, "-*_".contains(c), bare.allSatisfy({ $0 == c }) { try flush(); try leaveLists(0); try b.open("hr", [:], isEmpty: true); wasBlank = true; continue }
            // Notes
            if s.hasPrefix("[^"), let e = s.range(of: "]:"), s.distance(from: s.startIndex, to: e.lowerBound) < 60 {
                try flush()
                var body = String(s[e.upperBound...])
                while k < lines.endIndex, lines[k].hasPrefix("  ") || lines[k].hasPrefix("\t"), body.utf8.count < 20_000 { body += " " + lines[k]; k += 1 }
                notes.append((String(s[s.index(s.startIndex, offsetBy: 2)..<e.lowerBound]), body))
                continue
            }
            // Lists
            var item: (tag: String, start: String?, rest: Substring)?
            if let c = s.first, "-*+".contains(c), s.dropFirst().first == " " { item = ("ul", nil, s.dropFirst(2)) } else {
                let n = s.prefix { $0.isASCII && $0.isNumber }
                if (1...9).contains(n.count), let c = s.dropFirst(n.count).first, c == "." || c == ")", s.dropFirst(n.count + 1).first == " " { item = ("ol", String(n), s.dropFirst(n.count + 2)) }
            }
            if let i = item, wasBlank || !lists.isEmpty || i.tag == "ul" || i.start == "1" {
                try flush()
                try leaveLists(indent + 1)
                if let last = lists.last, last.indent == indent || (indent - last.indent) < 2, last.tag == i.tag { try b.close("li") } else {
                    if lists.count > 20 { try leaveLists(0) }
                    try b.open(i.tag, i.start.map { ["start": $0] } ?? [:], isEmpty: false); lists.append((indent, i.tag))
                }
                try b.open("li", [:], isEmpty: false)
                para = [i.rest.drop { $0 == " " }]
                wasBlank = false
                continue
            }
            if wasBlank, !lists.isEmpty, indent == 0 { try flush(); try leaveLists(0) }
            if wasBlank, lists.isEmpty, indent >= 4 {
                try b.open("pre", [:], isEmpty: false)
                try b.text(String(l.dropFirst(l.hasPrefix("\t") ? 1 : 4)) + "\n")
                while k < lines.endIndex, lines[k].hasPrefix("    ") || lines[k].hasPrefix("\t") { try b.text(String(lines[k].dropFirst(lines[k].hasPrefix("\t") ? 1 : 4)) + "\n"); k += 1 }
                try b.close("pre")
                continue
            }
            para.append(s)
            wasBlank = false
        }
        try flush(); try leaveLists(0); try setQuotes(0)
        if !notes.isEmpty {
            try b.open("hr", [:], isEmpty: true)
            for (n, body) in notes { try b.open("p", ["id": "note-" + n], isEmpty: false); try b.text("[\(n)] "); try inline(body[...], b); try b.close("p") }
        }
        try b.end()
        func heading(_ h: Int, _ s: Substring) throws(Trouble) {
            // As other programs name them, for links inside the file
            var id = String(s.lowercased().compactMap { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : $0 == " " ? "-" : nil })
            if let n = used[id] { used[id] = n + 1; id += "-\(n)" } else { used[id] = 1 }
            if title.isEmpty, h == 1 { title = String(s) }
            try b.open("h\(h)", ["id": id], isEmpty: false); try inline(s, b); try b.close("h\(h)")
        }
        return try done(b, .markdown, title)
    }
    /// Emphasis, code, links. Every search for an end is limited, so a line full of stars takes no time.
    private static func inline(_ line: Substring, _ b: Builder) throws(Trouble) {
        let c = Array(line)
        var k = 0, plain = "", open: [String] = []
        func say() throws(Trouble) { if !plain.isEmpty { try b.text(plain); plain = "" } }
        func end(_ x: String, from: Int) -> Int? { let w = Array(x), stop = min(c.count - w.count, from + 2_000); var i = from; while i <= stop { if c[i] == "\\" { i += 2; continue }; if c[i] == w[0], (0..<w.count).allSatisfy({ c[i + $0] == w[$0] }) { return i }; i += 1 }; return nil }
        while k < c.count {
            let x = c[k]
            if x == "\\", k + 1 < c.count, c[k + 1].isPunctuation || c[k + 1].isSymbol { plain.append(c[k + 1]); k += 2; continue }
            if x == "`" {
                let n = c[k...].prefix { $0 == "`" }.count
                if n <= 4, let e = end(String(repeating: "`", count: n), from: k + n) { try say(); try b.open("code", [:], isEmpty: false); try b.text(String(c[(k + n)..<e])); try b.close("code"); k = e + n; continue }
                plain += String(repeating: "`", count: n); k += n; continue
            }
            if x == "*" || x == "_" || (x == "~" && k + 1 < c.count && c[k + 1] == "~") {
                let n = min(2, c[k...].prefix { $0 == x }.count), tag = x == "~" ? "s" : n == 2 ? "strong" : "em"
                let isBefore = k == 0 || !(c[k - 1].isLetter || c[k - 1].isNumber), next = k + n < c.count ? c[k + n] : " "
                if open.last == tag, k > 0, !c[k - 1].isWhitespace, x != "_" || !(next.isLetter || next.isNumber) { try say(); try b.close(tag); open.removeLast(); k += n; continue }
                if !next.isWhitespace, x != "_" || isBefore, open.count < 6, !open.contains(tag), end(String(repeating: x, count: n), from: k + n) != nil { try say(); try b.open(tag, [:], isEmpty: false); open.append(tag); k += n; continue }
                plain += String(repeating: x, count: n); k += n; continue
            }
            if x == "[", k + 1 < c.count, c[k + 1] == "^", let e = end("]", from: k + 2), e - k < 60 {
                try say()
                let n = String(c[(k + 2)..<e])
                try b.open("sup", [:], isEmpty: false); try b.open("a", ["href": "#note-" + n], isEmpty: false); try b.text(n); try b.close("a"); try b.close("sup")
                k = e + 1
                continue
            }
            let isPicture = x == "!" && k + 1 < c.count && c[k + 1] == "["
            if x == "[" || isPicture, let m = end("](", from: k + 1), let e = end(")", from: m + 2) {
                let words = String(c[(k + (isPicture ? 2 : 1))..<m]), to = String(c[(m + 2)..<e]).split(separator: " ").first.map(String.init) ?? ""
                try say()
                if isPicture { try b.open("img", ["alt": words, "src": to], isEmpty: true) } else { try b.open("a", ["href": to], isEmpty: false); try b.text(words); try b.close("a") }
                k = e + 1
                continue
            }
            if x == "<", let e = end(">", from: k + 1), e - k < 500 { let s = String(c[(k + 1)..<e]); if Builder.web(s) != nil { try say(); try b.open("a", ["href": s], isEmpty: false); try b.text(s); try b.close("a"); k = e + 1; continue } }
            plain.append(x)
            k += 1
        }
        try say()
        for t in open.reversed() { try b.close(t) }
    }
}
