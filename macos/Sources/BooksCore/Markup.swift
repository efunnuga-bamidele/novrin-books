import Foundation

/// Takes XHTML, HTML and the XML of a book apart, in one pass and without recursion. Knows no document types and no entities but the fixed ones of HTML,
/// so nothing can grow and nothing is fetched. Wrong markup is read as well as possible.
struct Markup {
    enum Token {
        case open(name: String, attributes: [String: String], isEmpty: Bool)
        case close(String)
        case text(String)
    }
    private let b: [UInt8]
    private var at = 0
    /// In XML every element may be empty with `/>`.
    let isXML: Bool
    /// Inside `script` or `style`: everything up to the end tag is raw.
    private var raw: String?

    init(_ text: String, isXML: Bool) { b = Array(text.utf8); self.isXML = isXML }

    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || (9...13).contains(c) }
    private static func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) || c >= 128 || c == 95 }
    private func string(_ r: Range<Int>) -> String { String(decoding: b[r], as: UTF8.self) }
    private func find(_ s: StaticString, from: Int) -> Int? {
        let n = s.utf8CodeUnitCount, p = s.utf8Start
        guard b.count >= n else { return nil }
        var k = from
        let last = b.count - n
        while k <= last { if b[k] == p[0] { var m = 1; while m < n, b[k + m] == p[m] { m += 1 }; if m == n { return k } }; k += 1 }
        return nil
    }
    /// Without the prefix of its language, in small letters.
    static func plain(_ s: some StringProtocol) -> String { let t = s.lowercased(); return t.lastIndex(of: ":").map { String(t[t.index(after: $0)...]) } ?? t }

    // Once an end is not found, it is not looked for again: otherwise a file full of `<!--` would take for ever
    private var noComment = false, noData = false, noAsk = false

    mutating func next() -> Token? {
        while at < b.count {
            if let r = raw {
                raw = nil
                // Up to `</script`
                let want = Array(("</" + r).utf8), start = at
                var k = at
                while k < b.count {
                    if b[k] == 60, k + want.count <= b.count, (0..<want.count).allSatisfy({ (b[k + $0] | ((65...90).contains(b[k + $0]) ? 32 : 0)) == want[$0] }) { break }
                    k += 1
                }
                at = k
                if k > start { return .text(string(start..<k)) }
                continue
            }
            if b[at] != 60 {
                let start = at
                while at < b.count, b[at] != 60 { at += 1 }
                return .text(Entities.solve(b[start..<at]))
            }
            guard at + 1 < b.count else { at = b.count; return .text("<") }
            let c = b[at + 1]
            if c == 33 {
                if at + 3 < b.count, b[at + 2] == 45, b[at + 3] == 45 {
                    if !noComment, let e = find("-->", from: at + 4) { at = e + 3; continue }
                    noComment = true
                } else if at + 8 < b.count, string(at + 2..<at + 9) == "[CDATA[" {
                    if !noData, let e = find("]]>", from: at + 9) { let s = string(at + 9..<e); at = e + 3; if s.isEmpty { continue }; return .text(s) }
                    noData = true
                }
                skipDeclaration()
                continue
            }
            if c == 63 {
                if !noAsk, let e = find("?>", from: at + 2) { at = e + 2 } else { noAsk = true; skipDeclaration() }
                continue
            }
            if c == 47 {
                var k = at + 2
                let start = k
                while k < b.count, b[k] != 62, !Self.isSpace(b[k]) { k += 1 }
                let name = Self.plain(string(start..<k))
                while k < b.count, b[k] != 62 { k += 1 }
                at = min(b.count, k + 1)
                return .close(name)
            }
            guard Self.isLetter(c) else { at += 1; return .text("<") }
            return tag()
        }
        return nil
    }
    /// `<!DOCTYPE … [ … ]>` and the like, with everything in it.
    private mutating func skipDeclaration() {
        var depth = 0
        while at < b.count {
            let c = b[at]
            at += 1
            if c == 91 { depth += 1 } else if c == 93 { depth -= 1 } else if c == 62, depth <= 0 { return }
        }
    }
    private mutating func tag() -> Token {
        var k = at + 1
        let start = k
        while k < b.count, b[k] != 62, b[k] != 47, !Self.isSpace(b[k]) { k += 1 }
        let name = Self.plain(string(start..<k))
        var a: [String: String] = [:], isEmpty = false
        while k < b.count {
            while k < b.count, Self.isSpace(b[k]) { k += 1 }
            guard k < b.count else { break }
            if b[k] == 62 { k += 1; break }
            if b[k] == 47 { k += 1; if k < b.count, b[k] == 62 { isEmpty = true; k += 1; break }; continue }
            let n = k
            while k < b.count, b[k] != 61, b[k] != 62, b[k] != 47, !Self.isSpace(b[k]) { k += 1 }
            if k == n { k += 1; continue }
            let key = string(n..<k).lowercased()
            while k < b.count, Self.isSpace(b[k]) { k += 1 }
            var value = ""
            if k < b.count, b[k] == 61 {
                k += 1
                while k < b.count, Self.isSpace(b[k]) { k += 1 }
                if k < b.count, b[k] == 34 || b[k] == 39 {
                    let q = b[k], v = k + 1
                    k = v
                    while k < b.count, b[k] != q { k += 1 }
                    value = Entities.solve(b[v..<k])
                    k = min(b.count, k + 1)
                } else {
                    let v = k
                    while k < b.count, b[k] != 62, !Self.isSpace(b[k]) { k += 1 }
                    value = Entities.solve(b[v..<k])
                }
            }
            if a.count < 100, a[key] == nil { a[key] = value }
        }
        at = k
        if !isEmpty || !isXML, ["script", "style", "title"].contains(name) { if name == "title" { isEmpty = false } else { raw = name } }
        return .open(name: name, attributes: a, isEmpty: isEmpty && isXML)
    }
}

/// An element of the small XML files of a book: its list of contents and the like.
final class Node {
    let name: String, attributes: [String: String]
    fileprivate(set) var children: [Node] = [], text = ""
    init(_ n: String, _ a: [String: String]) { (name, attributes) = (n, a) }
    /// By its name without the prefix.
    subscript(_ a: String) -> String? { attributes[a] ?? attributes.first { Markup.plain($0.key) == a }?.value }
    func first(_ n: String) -> Node? { children.first { $0.name == n } }
    func all(_ n: String) -> [Node] { children.filter { $0.name == n } }
    /// All elements beneath with that name, in their order. Nesting is limited, so this may call itself.
    func deep(_ n: String) -> [Node] { children.flatMap { ($0.name == n ? [$0] : []) + $0.deep(n) } }
    var whole: String { text + children.map(\.whole).joined(separator: " ") }

    static func read(_ text: String) -> Node {
        let root = Node("", [:])
        var m = Markup(text, isXML: true), stack = [root], count = 0
        while let t = m.next(), count < 500_000 {
            count += 1
            switch t {
            case .open(let n, let a, let isEmpty):
                let e = Node(n, a)
                stack[stack.count - 1].children.append(e)
                if !isEmpty, stack.count < Limits.depth { stack.append(e) }
            case .close(let n): if let k = stack.lastIndex(where: { $0.name == n }), k > 0 { stack.removeSubrange(k...) }
            case .text(let s): stack[stack.count - 1].text += s
            }
        }
        return root
    }
}

/// Bytes to text.
enum Letters {
    static func read(_ d: Data, isMarkup: Bool) throws(Trouble) -> String {
        var s: String
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { s = String(decoding: d.dropFirst(3), as: UTF8.self) } else if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) {
            guard let t = String(data: d, encoding: .utf16) else { throw .damaged }
            s = t
        } else if let t = String(data: d, encoding: .utf8) { s = t } else {
            var code = CFStringBuiltInEncodings.windowsLatin1.rawValue
            if isMarkup {
                let head = String(decoding: d.prefix(1_024), as: UTF8.self)
                if let r = head.range(of: #"(encoding|charset)\s*=\s*["']?[A-Za-z0-9_\-]+"#, options: .regularExpression), let n = head[r].split(whereSeparator: { "=\"' ".contains($0) }).last {
                    let c = CFStringConvertIANACharSetNameToEncoding(String(n) as CFString)
                    if c != kCFStringEncodingInvalidId, c != CFStringBuiltInEncodings.UTF8.rawValue { code = c }
                }
            }
            if let t = CFStringCreateWithBytes(nil, Array(d), d.count, code, false) { s = t as String } else { s = String(decoding: d, as: UTF8.self) }
        }
        s.makeContiguousUTF8()
        return s
    }
}
