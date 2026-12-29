import CryptoKit
import Foundation

/// Something the user should read, in their words.
public struct Trouble: Error, LocalizedError, Equatable, Sendable {
    public let text: String
    public init(_ t: String) { text = t }
    public var errorDescription: String? { text }
    static func system(_ code: Int32 = errno) -> Trouble { Trouble(String(cString: strerror(code))) }
    static let damaged = Trouble("The file is damaged or not complete.")
}

public enum Limits {
    public static let file = 500 << 20, parts = 20_000, text = 64 << 20, letters = 30_000_000
    static let styles = 4 << 20, rules = 10_000, compares = 50_000_000, depth = 200
    static let picture = 64 << 20, dots = 100_000_000, pages = 20_000
    /// Where long parts and long paragraphs are cut.
    static let part = 60_000, paragraph = 8_000
    /// Blocks, spans and links in one book.
    static let marks = 6_000_000
}

/// A place in a book: the number of a part, and of a UTF-16 unit in its text.
public struct Place: Codable, Hashable, Comparable, Sendable {
    public var part: Int, at: Int
    public init(_ part: Int, _ at: Int) { (self.part, self.at) = (part, at) }
    public static func < (a: Place, b: Place) -> Bool { (a.part, a.at) < (b.part, b.at) }
}

/// Does something with files on a thread of its own. `Task.detached` has only as many threads as the Mac has cores: a server that does not answer would hold up everything else.
public func apart<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, any Error>) in
        let t = Thread { c.resume(with: autoreleasepool { Result { try body() } }) }
        t.stackSize = 8 << 20
        t.qualityOfService = .userInitiated
        t.start()
    }
}

public enum Digest {
    public static func hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    /// Tells whether the text of a part is still the same.
    static func print(_ s: String) -> String { String(hex(Data(s.utf8)).prefix(16)) }
}

final class Flag: @unchecked Sendable {
    private let turn = NSLock()
    private var on = false
    var isSet: Bool { turn.withLock { on } }
    func set(_ x: Bool) { turn.withLock { on = x } }
}

extension String {
    /// Without what could disturb a line of the window: signs that steer, and too much of it.
    func tidy(_ most: Int = 300) -> String {
        var out = "", isGap = false
        for u in unicodeScalars.prefix(most * 4) {
            if u.properties.isWhitespace || u.value < 32 || u.value == 127 { isGap = !out.isEmpty; continue }
            if (0x202A...0x202E).contains(u.value) || (0x2066...0x2069).contains(u.value) || u.value == 0xFFFC || u.value == 0xFEFF { continue }
            if isGap { out += " "; isGap = false }
            out.unicodeScalars.append(u)
        }
        return String(out.prefix(most))
    }
}
