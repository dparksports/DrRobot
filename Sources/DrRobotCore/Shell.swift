import Foundation

public enum ShellError: Error, CustomStringConvertible, Sendable {
    case launchFailed(String)
    case timedOut(String)

    public var description: String {
        switch self {
        case .launchFailed(let p): return "launch failed: \(p)"
        case .timedOut(let p): return "timed out: \(p)"
        }
    }
}

public struct ShellResult: Sendable {
    public let out: String
    public let err: String
    public let code: Int32
    public var ok: Bool { code == 0 }

    public init(out: String, err: String, code: Int32) {
        self.out = out
        self.err = err
        self.code = code
    }
}

/// The same run, keeping the output as raw bytes — for things like a phone
/// screenshot, where the PNG stream must survive the pipe intact. Decoding it
/// to text would silently corrupt every byte above 127.
public struct ShellDataResult: Sendable {
    public let data: Data
    public let err: String
    public let code: Int32
    public var ok: Bool { code == 0 }
    /// The output as text, lossy for binary.
    public var text: String { String(data: data, encoding: .utf8) ?? "" }

    public init(data: Data, err: String, code: Int32) {
        self.data = data
        self.err = err
        self.code = code
    }
}

/// A tiny thread-safe flag.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    func isSet() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Reads a pipe to EOF on its own thread so the child can never block on a full pipe.
final class PipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var finished = false

    init(_ handle: FileHandle) {
        let t = Thread { [self] in
            let d = handle.readDataToEndOfFile()
            lock.lock(); data = d; finished = true; lock.unlock()
        }
        t.qualityOfService = .userInitiated
        t.start()
    }

    func snapshot() -> (data: Data, finished: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (data, finished)
    }
}

/// Runs a command to completion, draining both pipes concurrently (no deadlock),
/// with a watchdog that escalates SIGTERM → SIGKILL on timeout.
public enum Shell {
    /// How long a process gets to exit after SIGTERM before it is killed.
    public static var killGrace: TimeInterval = 2
    /// How long to keep waiting for output after exit when something downstream
    /// still holds the pipe open.
    static var drainGrace: TimeInterval = 5

    public static func run(_ launchPath: String,
                           _ args: [String],
                           timeout: TimeInterval = 60,
                           env: [String: String]? = nil) async throws -> ShellResult {
        let r = try await runData(launchPath, args, timeout: timeout, env: env)
        return ShellResult(out: r.text, err: r.err, code: r.code)
    }

    /// The same run, keeping stdout as raw bytes (`adb exec-out` for a screenshot).
    public static func runData(_ launchPath: String,
                               _ args: [String],
                               timeout: TimeInterval = 60,
                               env: [String: String]? = nil) async throws -> ShellDataResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        if let env {
            p.environment = (p.environment ?? ProcessInfo.processInfo.environment).merging(env) { _, n in n }
        }
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        do { try p.run() } catch { throw ShellError.launchFailed("\(launchPath): \(error.localizedDescription)") }
        let pid = p.processIdentifier
        let outReader = PipeReader(outPipe.fileHandleForReading)
        let errReader = PipeReader(errPipe.fileHandleForReading)

        let timedOut = Flag()
        let grace = killGrace
        let watchdog = Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            timedOut.set()
            kill(pid, SIGTERM)
            try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
            if !Task.isCancelled { kill(pid, SIGKILL) }
        }
        let status: Int32 = await withCheckedContinuation { cont in
            p.terminationHandler = { proc in cont.resume(returning: proc.terminationStatus) }
        }
        watchdog.cancel()
        if timedOut.isSet() { throw ShellError.timedOut(launchPath) }

        let (outData, errData) = await drain(outReader, errReader)
        return ShellDataResult(data: outData,
                               err: String(data: errData, encoding: .utf8) ?? "",
                               code: status)
    }

    /// Waits for both readers, giving up after `drainGrace` if a lingering
    /// grandchild keeps the write end open.
    private static func drain(_ a: PipeReader, _ b: PipeReader) async -> (Data, Data) {
        let deadline = Date().addingTimeInterval(drainGrace)
        while Date() < deadline {
            if a.snapshot().finished && b.snapshot().finished { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return (a.snapshot().data, b.snapshot().data)
    }
}
