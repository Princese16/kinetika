import Foundation
import KinetikaCore

public enum ModelError: LocalizedError, Equatable {
    case notInstalled(String), notLoggedIn(String), usedTool(String), ended(String), timeout, server(String)
    /// The entered key does not work.
    case badKey(String)
    /// Who cannot work for a while: why, and after how many seconds it is worth trying again.
    case resting(String, Double)
    public var errorDescription: String? {
        switch self {
        case .notInstalled(let n): L("\(n) was not found on this Mac.")
        case .notLoggedIn(let n): L("\(n) is not connected. Connect it in Kinetika's settings.")
        case .usedTool(let t): L("I stopped the model: it tried to use a tool (\(t)).")
        case .ended(let n): L("\(n) quit unexpectedly.")
        case .timeout: L("The model is taking too long to answer.")
        case .server(let m): m
        case .badKey(let n): L("The \(n) key was not accepted. Check it in Kinetika's settings.")
        case .resting(let m, _): m + "."
        }
    }
}

extension ModelError {
    /// The limit is reached or the service is overloaded: another model can do the same.
    var spent: Bool {
        guard case .server(let m) = self else { return false }
        let s = Text.fold(m)
        return ["limit", "quota", "overload", "credit", "429", "529", "503", "capacity", "at capacity", "too many"].contains { s.contains($0) }
    }
    /// For how long not to ask it and how to explain that.
    func pause(_ title: String) -> (Double, String) {
        switch self {
        case .resting(let m, let s): (s, m)
        case .badKey: (120, L("The \(title) key was not accepted"))
        case .server where spent: (600, L("\(title) has reached its limit"))
        default: (45, L("\(title) is not answering"))
        }
    }
    /// Whether it is worth asking another one instead of repeating it to the same.
    var elsewhere: Bool {
        switch self {
        case .resting: true
        case .notLoggedIn, .notInstalled, .ended, .timeout, .badKey: true
        case .server: spent
        case .usedTool: false
        }
    }
}

/// A process that is talked to in JSON lines.
final class LineProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    let lines: AsyncStream<[String: Any]>
    private let lock = NSLock()
    private var buffer = Data()

    /// Only the necessary environment variables: no foreign keys.
    static var environment: [String: String] {
        let e = ProcessInfo.processInfo.environment
        var out = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8"]
        for k in ["USER", "LOGNAME", "TMPDIR"] { out[k] = e[k] }
        return out
    }

    /// An empty folder, so that the model's program finds no files.
    static let emptyFolder: URL = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-empty", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }()

    init(_ path: String, _ arguments: [String], environment more: [String: String] = [:]) throws {
        var cont: AsyncStream<[String: Any]>.Continuation!
        lines = AsyncStream { cont = $0 }
        let c = cont!
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = Self.environment.merging(more) { $1 }
        process.currentDirectoryURL = Self.emptyFolder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self, !d.isEmpty else { h.readabilityHandler = nil; c.finish(); return }
            self.lock.lock()
            self.buffer.append(d)
            var ready: [Data] = []
            while let i = self.buffer.firstIndex(of: 10) {
                ready.append(self.buffer.subdata(in: self.buffer.startIndex..<i))
                self.buffer.removeSubrange(self.buffer.startIndex...i)
            }
            self.lock.unlock()
            for l in ready { if let o = try? JSONSerialization.jsonObject(with: l) as? [String: Any] { c.yield(o) } }
        }
        // If the process is already dead, writing must not kill the whole app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    var running: Bool { process.isRunning }

    func send(_ o: [String: Any]) throws {
        var d = try JSONSerialization.data(withJSONObject: o)
        d.append(10)
        try input.fileHandleForWriting.write(contentsOf: d)
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    deinit { stop() }

    /// A short command whose answer is text.
    static func run(_ path: String, _ args: [String], timeout: Double = 15) async -> (code: Int32, out: String)? {
        await withCheckedContinuation { k in
            DispatchQueue.global().async {
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                p.environment = environment
                p.currentDirectoryURL = emptyFolder
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = pipe
                p.standardError = pipe
                guard (try? p.run()) != nil else { k.resume(returning: nil); return }
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                let d = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                killer.cancel()
                k.resume(returning: (p.terminationStatus, String(decoding: d, as: UTF8.self)))
            }
        }
    }
}

func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await work() }
        g.addTask { try await Task.sleep(for: .seconds(seconds)); throw ModelError.timeout }
        defer { g.cancelAll() }
        return try await g.next()!
    }
}
