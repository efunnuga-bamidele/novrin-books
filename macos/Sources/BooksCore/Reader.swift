import Darwin
import Foundation
import PDFKit

/// What the app and its helper say to each other: a letter, a length, and that many bytes.
enum Wire {
    enum Job: String, Codable { case form, picture, page }
    struct Order: Codable { var job: Job, name = "", key = "", page = 0, side = 0, isKept = false }
    static let end = UInt8(ascii: "E"), trouble = UInt8(ascii: "T"), notReady = UInt8(ascii: "N"), order = UInt8(ascii: "O"), data = UInt8(ascii: "D")
    static func head(_ kind: UInt8, _ count: Int) -> Data { var d = Data([kind]); for k in 0..<8 { d.append(UInt8(truncatingIfNeeded: count >> (8 * k))) }; return d }
    static func count(_ d: Data) -> Int { d.dropFirst().reversed().reduce(0) { $0 << 8 | Int($1) } }
}

/// The helper: the app started with `--reader`, locked in by macOS. It gets the contents of books through a pipe and gives back what is in them.
public enum Reader {
    public static let word = "--reader"
    static let helper = "NovrinBooksReader"

    public static func serve() -> Never {
        let parent = getppid()
        // Ends with the app, also in the middle of a book
        let watch = Thread { while true { sleep(2); if getppid() != parent { _exit(0) } } }
        watch.stackSize = 1 << 19
        watch.start()
        // What frameworks print must not get into the answers
        let out = dup(STDOUT_FILENO)
        dup2(open("/dev/null", O_WRONLY), STDOUT_FILENO)
        dup2(open("/dev/null", O_WRONLY), STDERR_FILENO)
        func put(_ d: Data) { d.withUnsafeBytes { p in var at = 0; while at < p.count { let n = write(out, p.baseAddress! + at, min(p.count - at, 1 << 24)); if n <= 0 { if n < 0, errno == EINTR { continue }; _exit(0) }; at += n } } }
        func say(_ kind: UInt8, _ d: Data = Data()) { put(Wire.head(kind, d.count)); if !d.isEmpty { put(d) } }
        func take(_ want: UInt8) -> Data {
            func get(_ n: Int) -> Data { var d = Data(count: n), at = 0; while at < n { let k = d.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress! + at, min(n - at, 1 << 24)) }; if k < 0, errno == EINTR { continue }; if k <= 0 { _exit(0) }; at += k }; return d }
            let h = get(9)
            guard h[0] == want else { _exit(2) }
            return get(Wire.count(h))
        }
        var kept: (key: String, book: PDFDocument)?
        while true {
            guard let o = try? JSONDecoder().decode(Wire.Order.self, from: take(Wire.order)) else { _exit(2) }
            let data = take(Wire.data)
            autoreleasepool {
                do {
                    switch o.job {
                    case .form: say(Wire.end, try Convert.form(data, name: o.name))
                    case .picture: say(Wire.end, try Pictures.dots(data, side: o.side))
                    case .page:
                        if o.isKept { guard kept?.key == o.key else { say(Wire.notReady); return } } else { kept = (o.key, try Sheets.open(data)) }
                        say(Wire.end, try Sheets.page(kept!.book, o.page, width: o.side))
                    }
                } catch { say(Wire.trouble, Data(((error as? Trouble) ?? .damaged).text.utf8)) }
            }
        }
    }
}

/// The packaged app has the helper as a second program in `Contents/Helpers`: started from `Contents/MacOS` it would count as an app.
public func readerProgram(of app: Bundle = .main) -> URL {
    let own = app.bundleURL.appendingPathComponent("Contents/Helpers/\(Reader.helper)")
    return FileManager.default.isExecutableFile(atPath: own.path) ? own : app.executableURL!
}

/// The helper does not work; no book is to blame.
public struct NoHelper: Error, LocalizedError {
    var text = "The part of the app that reads books does not start. Quit the app and open it again. Your books and notes are not affected."
    public var errorDescription: String? { text }
}

/// Starts the helper, hands it one job at a time, and ends it when it hangs.
public final class ReaderHost: @unchecked Sendable {
    public struct Patience: Sendable { public var form = 120.0, sheets = 300.0, picture = 30.0, memory: UInt64 = 3 << 30; public init() {} }
    private enum Fall: Error { case crashed, slow, memory, forgot }

    private let program: URL, patience: Patience
    private let turn = NSLock()
    private var process: Process?, input: Int32 = -1, output: Int32 = -1, jobs = 0
    /// The PDF the helper has open.
    private var kept: String?
    private let stopping = Flag()
    /// It has answered once.
    private let hasWorked = Flag()
    public private(set) var starts = 0

    public init(program: URL, patience: Patience = Patience()) { (self.program, self.patience) = (program, patience) }
    deinit { end() }

    private static let sandbox = "/usr/bin/sandbox-exec"
    /// Everything is allowed that macOS needs for its own frameworks; what could carry a book away or change one is not.
    static func rules(program: String) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return """
        (version 1)(allow default)
        (deny network*)
        (deny file-write*)(allow file-write* (literal "/dev/null"))
        (deny file-read-data (subpath "/Users") (subpath "/Volumes") (subpath "/private/var/folders") (subpath "/private/tmp") (subpath "/private/var/tmp") (subpath "/Network") (subpath "/Library/Application Support") (subpath "/Library/Preferences") (subpath "/Library/Keychains") (subpath "/private/var/log") (subpath "/Library/Logs") (subpath "/Applications") (subpath "/opt") (subpath "/usr/local") (subpath "/private/etc"))
        (allow file-read-data (literal \(q(program))) (literal \(q((program as NSString).deletingLastPathComponent))))
        (deny process-fork)(deny process-exec)(allow process-exec (literal \(q(program))))
        (deny user-preference-write)(deny user-preference-read)(deny distributed-notification-post)(deny authorization-right-obtain)(deny job-creation)
        (deny appleevent-send)(deny signal (target others))
        (deny mach-lookup (global-name-regex #"^com\\.apple\\.pasteboard") (global-name-regex #"^com\\.apple\\.coreservices\\.(launchservicesd|appleevents|quarantine)") (global-name "com.apple.nsurlsessiond") (global-name "com.apple.dnssd.service") (global-name-regex #"^com\\.apple\\.(SecurityServer|securityd|secd|security\\.|accountsd|cloudd|bird|CoreLocation|identityservicesd)") (global-name-regex #"^com\\.apple\\.(metadata|spotlight)"))
        """
    }

    private func start() throws {
        end()
        // As the lock compares it: Foundation would leave out /private
        guard let real = realpath(program.path, nil).map({ h in defer { free(h) }; return String(cString: h) }) else { throw NoHelper(text: "The app was moved or deleted. Quit it and open it again.") }
        guard FileManager.default.isExecutableFile(atPath: Self.sandbox) else { throw NoHelper(text: "This macOS has no way to lock the reader in, so no book is read.") }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Self.sandbox)
        p.arguments = ["-p", Self.rules(program: real), real, Reader.word]
        p.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.standardInput = i
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw NoHelper() }
        (input, output) = (dup(i.fileHandleForWriting.fileDescriptor), dup(o.fileHandleForReading.fileDescriptor))
        for f in [input, output] { _ = fcntl(f, F_SETFL, fcntl(f, F_GETFL) | O_NONBLOCK); _ = fcntl(f, F_SETFD, FD_CLOEXEC) }
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        try? i.fileHandleForWriting.close()
        try? o.fileHandleForReading.close()
        (process, jobs, kept) = (p, 0, nil)
        starts += 1
    }
    private func end() {
        if input >= 0 { close(input) }
        if output >= 0 { close(output) }
        (input, output, kept) = (-1, -1, nil)
        if let p = process, p.isRunning {
            kill(p.processIdentifier, SIGKILL)
            // One that waits for a dead server cannot be ended; it is left behind instead of waited for
            for _ in 0..<100 where p.isRunning { usleep(10_000) }
        }
        process = nil
    }
    /// Ends the helper, also in the middle of a book. The next job starts a new one.
    public func stop() { stopping.set(true); turn.withLock { end() }; stopping.set(false) }

    private func memory() -> UInt64 {
        guard let p = process else { return 0 }
        var r = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p.processIdentifier, RUSAGE_INFO_V2, $0) } }
        return ok == 0 ? r.ri_phys_footprint : 0
    }

    /// One order and its answer.
    private func run(_ order: Wire.Order, _ data: Data, whole: Double, most: Int) throws -> Data {
        try turn.withLock {
            var o = order
            // A fresh helper now and then gives back what frameworks do not
            if process?.isRunning != true || jobs >= 500 || memory() > 1_000 << 20 { try start() }
            o.isKept = o.job == .page && kept == o.key
            let first = jobs == 0
            jobs += 1
            var isDone = false
            // Whatever goes wrong, the next book gets a new helper
            defer { if !isDone { end() } }
            let payload = o.isKept ? Data() : data
            let begin = ProcessInfo.processInfo.systemUptime
            func wait(_ f: Int32, _ e: Int32) throws {
                while true {
                    if stopping.isSet { throw CancellationError() }
                    var p = pollfd(fd: f, events: Int16(e), revents: 0)
                    let n = poll(&p, 1, 50)
                    // Also when it answers, but only drop by drop
                    if ProcessInfo.processInfo.systemUptime - begin > whole { throw Fall.slow }
                    if n > 0 { return }
                    if memory() > patience.memory { throw Fall.memory }
                }
            }
            func send(_ d: Data) throws {
                try d.withUnsafeBytes { p in
                    var at = 0
                    while at < p.count {
                        let n = write(input, p.baseAddress! + at, min(p.count - at, 1 << 20))
                        if n > 0 { at += n } else if errno == EAGAIN { try wait(input, POLLOUT) } else if errno != EINTR { throw first && at == 0 ? NoHelper() : Fall.crashed }
                    }
                }
            }
            func get(_ count: Int) throws -> Data {
                var d = Data(), box = [UInt8](repeating: 0, count: min(max(count, 1), 1 << 20))
                // Room only for what really comes
                while d.count < count {
                    let n = Darwin.read(output, &box, min(box.count, count - d.count))
                    if n > 0 { d.append(contentsOf: box[0..<n]) } else if n < 0, errno == EAGAIN { try wait(output, POLLIN) } else if n == 0 || errno != EINTR { throw Fall.crashed }
                }
                return d
            }
            do {
                let text = try JSONEncoder().encode(o)
                try send(Wire.head(Wire.order, text.count) + text)
                try send(Wire.head(Wire.data, payload.count))
                try send(payload)
                let h = try get(9), n = Wire.count(h)
                guard n >= 0, n <= most else { throw Fall.crashed }
                let d = try get(n)
                switch h[0] {
                case Wire.trouble: isDone = true; throw Trouble(String(decoding: d, as: UTF8.self).tidy())
                case Wire.notReady: throw Fall.forgot
                case Wire.end: isDone = true; hasWorked.set(true); if o.job == .page { kept = o.key }; return d
                default: throw Fall.crashed
                }
            } catch let f as Fall {
                switch f {
                case .slow: throw Trouble("Reading it took too long, so it was stopped.")
                case .memory: throw Trouble("Reading it needed too much memory, so it was stopped.")
                case .crashed, .forgot: throw Trouble("The file is damaged in a way that ended the reader. Nothing else is affected.")
                }
            }
        }
    }

    /// A book to its reading form, checked.
    public func form(_ d: Data, name: String) throws -> Data {
        // Before a first book is blamed, the helper must have shown that it works at all
        if !hasWorked.isSet { do { _ = try run(.init(job: .form, name: "a.txt"), Data("a".utf8), whole: patience.form, most: 1 << 20) } catch is CancellationError { throw CancellationError() } catch { if !hasWorked.isSet { throw NoHelper() } } }
        let out = try run(.init(job: .form, name: name), d, whole: d.prefix(1_024).range(of: Data("%PDF-".utf8)) != nil ? patience.sheets : patience.form, most: 1 << 30)
        _ = try Form(out)
        return out
    }
    public func picture(_ d: Data, side: Int) throws -> Drawing {
        guard let p = Drawing(wire: try run(.init(job: .picture, side: side), d, whole: patience.picture, most: 200 << 20)) else { throw Trouble.damaged }
        return p
    }
    /// `key` names the book; its bytes go over only once.
    public func page(key: String, _ n: Int, width: Int, _ d: Data) throws -> Drawing {
        guard let p = Drawing(wire: try run(.init(job: .page, key: key, page: n, side: width), d, whole: patience.picture, most: 200 << 20)) else { throw Trouble.damaged }
        return p
    }
}
