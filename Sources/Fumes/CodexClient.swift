import Darwin
import Foundation
import FumesCore

@MainActor
final class CodexClient {
    var receive: (Result<[Reading], CLIError>) -> Void = { _ in }
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var pending: Int?
    private var sequence = 0
    private var deadline = Date.distantFuture
    private var next = Date.distantPast
    private var backoff: TimeInterval = 5
    private var refreshPending = false
    private let timeout: TimeInterval
    private let isolatedHome: URL?
    private(set) var path: String?
    private(set) var blocked = false
    private var loop: Task<Void, Never>?

    init(timeout: TimeInterval = 15, isolatedHome: URL? = nil) {
        self.timeout = timeout
        self.isolatedHome = isolatedHome
    }

    func start(_ configured: String) {
        stop()
        guard let executable = Provider.codex.locate(configured) else { receive(.failure(.missing)); return }
        path = executable
        backoff = 5
        next = .distantPast
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func refresh() {
        if pending == nil { next = .distantPast }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        path = nil
        close()
    }

    private func close() {
        try? input?.close()
        try? output?.close()
        process?.stopCLI()
        process = nil
        input = nil
        output = nil
        pending = nil
        refreshPending = false
        buffer.removeAll()
    }

    private func fail(_ error: CLIError) {
        close()
        next = Date().addingTimeInterval(backoff)
        backoff = min(300, backoff * 2)
        receive(.failure(error))
    }

    private func launch(_ path: String) throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = ["app-server", "-c", "analytics.enabled=false"]
        var environment = ["PATH": Process.cliPath(path)]
        if let isolatedHome {
            environment["HOME"] = isolatedHome.path
            environment["CODEX_HOME"] = isolatedHome.path
            child.arguments?.append(contentsOf: ["-c", "cli_auth_credentials_store=\"file\""])
        } else {
            environment["HOME"] = NSHomeDirectory()
        }
        child.environment = environment
        child.currentDirectoryURL = isolatedHome ?? URL(fileURLWithPath: "/")
        let stdin = Pipe(), stdout = Pipe()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        try child.run()
        process = child
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        guard fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1,
              fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETFL, O_NONBLOCK) != -1,
              fcntl(stdout.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK) != -1 else {
            throw CLIError.stopped
        }
        sequence = 1
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"fumes","version":"\#(version)"}}}"#)
    }

    private func send(_ string: String) throws {
        guard let input else { throw CLIError.stopped }
        try input.write(contentsOf: Data((string + "\n").utf8))
        pending = sequence
        deadline = Date().addingTimeInterval(timeout)
    }

    private func readQuotas() throws {
        sequence += 1
        refreshPending = false
        try send(#"{"id":\#(sequence),"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}"#)
    }

    private func tick() {
        guard let path else { return }
        do {
            if process == nil {
                if Date() >= next { try launch(path) }
                return
            }
            guard let output else { throw CLIError.stopped }
            if pending != nil && Date() > deadline { throw CLIError.timeout }
            var chunk = [UInt8](repeating: 0, count: 16384)
            for _ in 0..<16 {
                let count = Darwin.read(output.fileDescriptor, &chunk, chunk.count)
                if count < 0 && (errno == EAGAIN || errno == EINTR) { break }
                guard count > 0 else { throw CLIError.stopped }
                buffer.append(contentsOf: chunk.prefix(count))
                guard buffer.count <= 1024 * 1024 else { throw CLIError.invalid }
                while let end = buffer.firstIndex(of: 10) {
                    let line = buffer.prefix(upTo: end)
                    buffer.removeSubrange(...end)
                    switch codex(line, pending: pending, at: Date()) {
                    case .initialized:
                        try send(#"{"method":"initialized"}"#)
                        try readQuotas()
                    case .snapshot(let readings, let unavailable):
                        blocked = unavailable
                        pending = nil
                        backoff = 5
                        next = Date().addingTimeInterval(refreshPending ? 5 : 300)
                        receive(.success(readings))
                    case .refresh:
                        if pending != nil { refreshPending = true }
                        else { next = min(next, Date().addingTimeInterval(1)) }
                    case .ignored: break
                    case .failed(let error): throw error
                    }
                }
            }
            if pending == nil && Date() >= next { try readQuotas() }
        } catch { fail(error as? CLIError ?? .stopped) }
    }
}
