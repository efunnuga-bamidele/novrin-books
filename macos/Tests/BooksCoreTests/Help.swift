import Foundation
import Testing
@testable import BooksCore

/// The app itself, built with the tests; it is its own helper. `BOOKS_PROGRAM=<file>` tries the helper of a packaged app instead.
let program: URL = ProcessInfo.processInfo.environment["BOOKS_PROGRAM"].map { URL(fileURLWithPath: $0) } ?? Bundle(for: Bed.self).bundleURL.deletingLastPathComponent().appendingPathComponent("NovrinBooks")

struct FolderTrash: TrashCan {
    let folder: URL
    var refuses = false
    func put(_ u: URL) throws -> URL? {
        if refuses { throw Trouble("no Trash here") }
        let to = folder.appendingPathComponent(UUID().uuidString.prefix(6) + " " + u.lastPathComponent)
        try FileManager.default.moveItem(at: u, to: to)
        return to
    }
}
/// A folder of its own for one test, gone afterwards.
final class Bed {
    let url: URL
    private(set) var keeper: Keeper
    private let trash: FolderTrash
    init(refuses: Bool = false, patience: ReaderHost.Patience = .init()) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("books-test-\(UUID().uuidString)", isDirectory: true)
        for n in ["in", "bin"] { try FileManager.default.createDirectory(at: url.appendingPathComponent(n), withIntermediateDirectories: true) }
        trash = FolderTrash(folder: url.appendingPathComponent("bin"), refuses: refuses)
        keeper = Keeper(place: url.appendingPathComponent("app"), program: program, trash: trash, patience: patience)
        #expect(try keeper.claim())
        try keeper.open()
    }
    deinit { keeper.stop(); try? FileManager.default.removeItem(at: url) }
    var app: URL { url.appendingPathComponent("app") }
    func file(_ name: String, _ d: Data) throws -> URL { let u = url.appendingPathComponent("in/" + name); try d.write(to: u); return u }
    @discardableResult func add(_ name: String, _ d: Data) throws -> Book {
        switch try keeper.add(file(name, d)) { case .new(let b), .there(let b), .back(let b, _): return b }
    }
    /// The app is ended and started again.
    func again(_ between: () throws -> Void = {}) throws {
        keeper.stop()
        try between()
        keeper = Keeper(place: app, program: program, trash: trash)
        #expect(try keeper.claim())
        try keeper.open()
    }
    static func trouble(_ body: () throws -> Void) -> String? { do { try body(); return nil } catch { return (error as? Trouble)?.text ?? "\(error)" } }
}
func form(_ d: Data, _ name: String = "book.epub") throws -> Form { try Form(Convert.form(d, name: name)) }
func trouble(_ d: Data, _ name: String = "book.epub") -> String { do { _ = try form(d, name); return "" } catch { return (error as? Trouble)?.text ?? "\(error)" } }
extension Form {
    var whole: String { head.parts.indices.map { (try? part($0).data.text) ?? "?" }.joined(separator: "\n") }
    func find(_ s: String) -> (Part, NSRange)? { for n in head.parts.indices { if let p = try? part(n) { let r = p.text.range(of: s); if r.location != NSNotFound { return (p, r) } } }; return nil }
    func ink(_ s: String) -> Ink { guard let (p, r) = find(s) else { return .init(rawValue: -1) }; return p.data.spans.first { $0.a <= r.location && $0.b >= r.location + r.length }?.ink ?? [] }
    func block(_ s: String) -> Block? { find(s).flatMap { p, r in p.data.blocks.first { $0.a <= r.location && $0.b >= r.location + r.length } } }
}
