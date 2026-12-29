import Darwin
import Foundation
import PDFKit
import Testing
@testable import BooksCore

/// The real helper, locked in by macOS.
@Suite struct ReaderTests {
    @Test func theHelperReadsBooksAndPictures() throws {
        let h = ReaderHost(program: program), d = Samples.story()
        defer { h.stop() }
        #expect(try h.form(d, name: "a.epub") == Convert.form(d, name: "a.epub"))
        #expect(try Form(h.form(Data("One.\n\nTwo.".utf8), name: "a.txt")).whole.contains("Two."))
        let p = try h.picture(Samples.picture(3, 600, 400), side: 300)
        #expect(p.image.width == 300 && p.image.height == 200)
        #expect(Bed.trouble { _ = try h.picture(Data("no picture".utf8), side: 300) } != nil)
        #expect(Bed.trouble { _ = try h.form(Data([1, 2, 3, 0, 9]), name: "a.xyz") } != nil)
        // A refusal is an answer; the helper goes on
        #expect(h.starts == 1)
    }
    @Test func aSlowBookIsStoppedAndTheNextOneIsRead() throws {
        var w = ReaderHost.Patience()
        w.form = 0.3
        let h = ReaderHost(program: program, patience: w)
        defer { h.stop() }
        #expect(Bed.trouble { _ = try h.form(Samples.long(20_000_000), name: "a.txt") } == "Reading it took too long, so it was stopped.")
        // The next one may need a moment more than that on a busy Mac
        var text: String?
        for _ in 0..<20 { text = try? Form(h.form(Data("Hello.".utf8), name: "b.txt")).whole; if text != nil { break } }
        #expect(text?.contains("Hello.") == true)
        #expect(h.starts >= 2)
    }
    @Test func aBookThatNeedsTooMuchMemoryIsStopped() throws {
        var w = ReaderHost.Patience()
        w.memory = 1 << 20
        let h = ReaderHost(program: program, patience: w)
        defer { h.stop() }
        #expect(Bed.trouble { _ = try h.form(Samples.long(20_000_000), name: "a.txt") } == "Reading it needed too much memory, so it was stopped.")
    }
    @Test func stoppingEndsItInTheMiddle() async throws {
        let h = ReaderHost(program: program), d = Samples.long(40_000_000)
        async let r = apart { Bed.trouble { _ = try h.form(d, name: "a.txt") } }
        while h.starts == 0 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(100))
        h.stop()
        #expect(try await r != nil)
        #expect(try Form(h.form(Data("Hello.".utf8), name: "b.txt")).whole.contains("Hello."))
        h.stop()
    }
    @Test func aProgramThatIsNoHelperIsNamed() {
        #expect(throws: NoHelper.self) { _ = try ReaderHost(program: URL(fileURLWithPath: "/nowhere/x")).form(Data("a".utf8), name: "a.txt") }
        #expect(Bed.trouble { _ = try ReaderHost(program: URL(fileURLWithPath: "/usr/bin/true")).form(Data("a".utf8), name: "a.txt") } != nil)
    }

    /// Runs a program of macOS inside the same lock.
    private func locked(_ p: String, _ a: [String], isFree: Bool = false) throws -> (Int32, String) {
        let t = Process(), o = Pipe()
        t.executableURL = URL(fileURLWithPath: isFree ? p : "/usr/bin/sandbox-exec")
        t.arguments = isFree ? a : ["-p", ReaderHost.rules(program: p), p] + a
        t.standardOutput = o; t.standardError = FileHandle.nullDevice; t.standardInput = FileHandle.nullDevice
        try t.run()
        let d = o.fileHandleForReading.readDataToEndOfFile()
        t.waitUntilExit()
        return (t.terminationStatus, String(decoding: d, as: UTF8.self))
    }
    @Test func theLockKeepsFilesNetworkAndProgramsAway() throws {
        let b = try Bed(), secret = try b.file("secret.txt", Data("private words".utf8))
        let real = try #require(realpath(secret.path, nil).map { String(cString: $0) })
        #expect(try locked("/bin/cat", [real], isFree: true).1 == "private words")
        #expect(try locked("/bin/cat", [real]).1 == "")
        #expect(try locked("/bin/cat", [real]).0 != 0)
        // The lock itself works: something harmless can be read
        #expect(try locked("/bin/cat", ["/System/Library/CoreServices/SystemVersion.plist"]).1.contains("ProductVersion"))
        let new = (real as NSString).deletingLastPathComponent + "/new"
        #expect(try locked("/usr/bin/touch", [new]).0 != 0)
        #expect(!FileManager.default.fileExists(atPath: new))
        #expect(try locked("/bin/rm", ["-f", real]).0 != 0)
        #expect(FileManager.default.fileExists(atPath: real))
        #expect(try locked("/usr/bin/env", ["/bin/echo", "out"], isFree: true).1 == "out\n")
        #expect(try locked("/usr/bin/env", ["/bin/echo", "out"]).1 == "")

        // A listener on this Mac only
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        var n = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(s, $0, n); listen(s, 5); getsockname(s, $0, &n) } }
        let port = String(UInt16(bigEndian: a.sin_port))
        #expect(try locked("/usr/bin/nc", ["-z", "-w", "3", "127.0.0.1", port], isFree: true).0 == 0)
        #expect(try locked("/usr/bin/nc", ["-z", "-w", "3", "127.0.0.1", port]).0 != 0)
    }
}

@Suite struct SheetTests {
    @Test func aPDFIsRead() throws {
        let f = try form(Samples.pdf(title: "Tide Tables", pages: 7), "a.pdf"), h = f.head
        #expect(h.kind == .pdf && h.isFixed && h.mayCopy && h.title == "Tide Tables" && h.authors == ["Tomas Reed"])
        #expect(h.parts.count == 7)
        #expect(h.contents.map { "\($0.title) \($0.depth) \($0.place.part)" } == ["Section 1 0 0", "Section 2 0 3", "Section 3 0 6"])
        #expect(f.whole.contains("Page 3 of Tide Tables"))
        #expect(f.cover != nil)
    }
    @Test func everyLetterHasItsBox() throws {
        let d = Samples.pdf(title: "Tide Tables", pages: 3), f = try form(d, "a.pdf"), h = ReaderHost(program: program)
        defer { h.stop() }
        for n in 0..<3 {
            let p = try h.page(key: "k", n, width: 600, d), t = try f.part(n)
            #expect(p.image.width == 600 && p.boxes.count == t.text.length)
            #expect(p.boxes.allSatisfy { $0.minX >= -0.01 && $0.maxX <= 1.01 && $0.minY >= -0.01 && $0.maxY <= 1.01 })
            // The title stands above everything else
            let r = t.text.range(of: "Page \(n + 1)"), later = t.text.range(of: ".")
            #expect(p.boxes[r.location].minY < p.boxes[later.location].minY && p.boxes[r.location].width > 0)
            #expect(p.boxes[r.location].minX < p.boxes[r.location + r.length - 1].minX)
        }
        #expect(try h.page(key: "k", 0, width: 600, d).spots.map(\.web) == ["https://example.org/pdf"])
        #expect(Bed.trouble { _ = try h.page(key: "k", 9, width: 600, d) } != nil)
        #expect(h.starts == 1)
        // A new helper has not seen the file yet
        h.stop()
        #expect(try h.page(key: "k", 1, width: 300, d).image.width == 300)
    }
    @Test func locksAreNamedAndKept() throws {
        #expect(trouble(Samples.pdf(title: "T", pages: 1, password: "abc"), "a.pdf").contains("password"))
        let f = try form(Samples.pdf(title: "T", pages: 1, mayCopy: false), "a.pdf")
        #expect(!f.head.mayCopy)
        #expect(trouble(Data("%PDF-1.4\nnothing".utf8), "a.pdf") != "")
        let d = Samples.pdf(title: "T", pages: 3)
        for n in [d.count / 3, d.count / 2, d.count - 60] { _ = trouble(d.prefix(n), "a.pdf") }
    }
}
