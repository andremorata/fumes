import Darwin
import Foundation
import FumesCore

extension Provider {
    func locate(_ configured: String) -> String? {
        var candidates = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            .map { $0 + "/" + command }
        if self == .codex { candidates.append("/Applications/Codex.app/Contents/Resources/codex") }
        if !configured.isEmpty { candidates = [(configured as NSString).expandingTildeInPath] }
        return candidates.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }
}

extension Process {
    static func cliPath(_ path: String) -> String {
        "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + URL(fileURLWithPath: path).deletingLastPathComponent().path
    }
}

@MainActor
final class UsageClient {
    var receive: (Result<[Reading], CLIError>) -> Void = { _ in }
    private let provider: Provider
    private let timeout: TimeInterval
    private let home: String
    private var loop: Task<Void, Never>?
    private var process: Process?

    init(_ provider: Provider, timeout: TimeInterval = 15, home: String = NSHomeDirectory()) {
        self.provider = provider
        self.timeout = timeout
        self.home = home
    }

    func stop() {
        loop?.cancel()
        if let child = process, child.isRunning {
            let pid = child.processIdentifier
            kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
        }
        process = nil
    }

    func refresh(_ configured: String) {
        if process == nil { start(configured) }
    }

    func start(_ configured: String) {
        let previous = loop
        stop()
        loop = Task { [weak self, provider, timeout, home] in
            await previous?.value
            var backoff: TimeInterval = 15
            while !Task.isCancelled, self != nil {
                let child = Process()
                self?.process = child
                let result: Result<[Reading], CLIError>
                let delay: TimeInterval
                do {
                    let readings = try await Self.run(child, provider, configured, home, timeout)
                    result = .success(readings)
                    delay = 300
                    backoff = 15
                } catch {
                    result = .failure(error as? CLIError ?? .commandFailed)
                    delay = backoff
                    backoff = min(300, backoff * 2)
                }
                guard !Task.isCancelled else { return }
                self?.process = nil
                self?.receive(result)
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private nonisolated static func run(_ child: Process, _ provider: Provider, _ configured: String,
                                        _ home: String, _ timeout: TimeInterval) async throws -> [Reading] {
        guard let path = provider.locate(configured) else { throw CLIError.missing }
        child.executableURL = URL(fileURLWithPath: path)
        switch provider {
        case .claude:
            child.arguments = ["-p", "/usage", "--output-format", "stream-json", "--verbose",
                               "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence", "--tools", ""]
        case .gemini:
            child.arguments = ["usage", "--json"]
        case .codex: throw CLIError.unsupported
        }
        child.environment = ["HOME": home, "USER": NSUserName(), "PATH": Process.cliPath(path)]
        child.currentDirectoryURL = URL(fileURLWithPath: "/")
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        child.standardOutput = pipe
        let output = pipe.fileHandleForReading
        guard fcntl(output.fileDescriptor, F_SETFL, O_NONBLOCK) != -1 else { throw CLIError.commandFailed }
        try Task.checkCancellation()
        try child.run()
        defer {
            try? output.close()
            child.stopCLI()
        }
        let deadline = ContinuousClock.now + .seconds(timeout)
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw CLIError.timeout }
            let n = Darwin.read(output.fileDescriptor, &chunk, chunk.count)
            if n > 0 {
                guard data.count + n <= 1024 * 1024 else { throw CLIError.oversized }
                data.append(contentsOf: chunk.prefix(n))
            } else {
                if n == 0 && !child.isRunning { break }
                if n < 0 && errno != EAGAIN && errno != EINTR { throw CLIError.commandFailed }
                try await Task.sleep(for: .milliseconds(25))
            }
        }
        let readings = try usage(data, provider: provider, at: Date())
        guard child.terminationStatus == 0 else { throw CLIError.commandFailed }
        return readings
    }
}
