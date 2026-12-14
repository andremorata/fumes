import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class UsageTests: XCTestCase {
    private let now = Date()

    private func run(_ provider: Provider, mode: String) async throws -> Result<[Reading], CLIError> {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let path = dir.appending(path: mode)
        if mode != "missing" {
            try Self.fake.write(to: path, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        }
        let client = UsageClient(provider, timeout: 5, home: dir.path)
        defer { client.stop() }
        var results = [Result<[Reading], CLIError>]()
        client.receive = { results.append($0) }
        client.start(path.path)
        try await Task.sleep(for: .milliseconds(50))
        if mode == "ok" || mode == "stall" {
            for _ in 0..<10 { client.refresh(path.path) }
        }
        // O caso stall inclui uma segunda execução no mesmo cliente.
        let deadline = Date().addingTimeInterval(12)
        while results.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(results.count, 1, "\(provider) / \(mode)")
        let result = try XCTUnwrap(results.first)
        if mode == "missing" { return result }
        let pid = try XCTUnwrap(Int32(String(contentsOf: dir.appending(path: "pid"), encoding: .utf8)))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
        if mode == "stall" {
            // Atualizar precisa funcionar no mesmo cliente depois do timeout.
            let ok = dir.appending(path: "ok")
            try fm.moveItem(at: path, to: ok)
            try fm.removeItem(at: dir.appending(path: "pid"))
            client.refresh(ok.path)
            while results.count == 1 && Date() < deadline { try await Task.sleep(for: .milliseconds(30)) }
            XCTAssertEqual(results.count, 2)
            XCTAssertEqual(try results.last?.get().count, 2)
        }
        if case .success(let readings) = result {
            let store = try Store(memory: false, directory: dir)
            for item in readings { _ = try store.add(item, now: Date()) }
            XCTAssertEqual(store.entries.count, 2)
            for file in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
                where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                let bytes = try Data(contentsOf: file)
                for field in ["usage_report", "result", "description", "prompt", "token", "email", "id", "path"] {
                    XCTAssertNil(bytes.range(of: Data(("PRIVATE_" + field).utf8)))
                }
            }
        }
        return result
    }

    func testClaudeCommandAndReport() async throws {
        let readings = try await run(.claude, mode: "ok").get()
        XCTAssertEqual(readings.map(\.minutes), [300, 10080])
        XCTAssertEqual(readings.map(\.used), [29, 86])
        let date = try XCTUnwrap(readings.first?.reset)
        let seconds = try Date("2026-12-14T18:59:59Z", strategy: .iso8601)
        XCTAssertEqual(date.timeIntervalSince(seconds), 0.527821, accuracy: 0.000001)
    }

    func testGeminiCommandAndBuckets() async throws {
        let readings = try await run(.gemini, mode: "ok").get()
        XCTAssertEqual(readings.map(\.minutes), [300, 10080])
        XCTAssertEqual(readings.first?.used ?? -1, 26.27, accuracy: 0.00001)
        XCTAssertEqual(readings.last?.used ?? -1, 88.01, accuracy: 0.00001)
        XCTAssertEqual(readings.first?.reset, try Date("2026-12-14T16:12:24Z", strategy: .iso8601))
    }

    func testMissingValuesAndScopedLimits() throws {
        let json = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[{"id":"gemini-weekly"},{"id":"gemini-5h","remaining_fraction":0.5},{"id":"3p-5h","remaining_fraction":0}]}]}}}"#
        let partial = try usage(Data(json.utf8), provider: .gemini, at: now)
        XCTAssertEqual(partial.map(\.used), [50])
        XCTAssertNil(partial.first?.reset)
        for fraction in ["null", "-1", "1.1", "true"] {
            let invalid = json.replacingOccurrences(of: "0.5", with: fraction)
            XCTAssertThrowsError(try usage(Data(invalid.utf8), provider: .gemini, at: now))
        }
        let mixed = json.replacingOccurrences(of: #""3p-5h","remaining_fraction":0"#, with: #""3p-5h","remaining_fraction":"invalid""#)
        XCTAssertEqual(try usage(Data(mixed.utf8), provider: .gemini, at: now), partial)
        let scoped = #"{"type":"assistant","usage_report":{"rate_limits":{"limits":[{"kind":"weekly_scoped","percent":80},{"kind":"session"},{"kind":"weekly_all","percent":101}]}}}"#
        XCTAssertThrowsError(try usage(Data(scoped.utf8), provider: .claude, at: now)) {
            XCTAssertEqual($0 as? CLIError, .noReport)
        }
        let resultOnly = #"{"type":"result","result":"login required 90%","usage_report":{"rate_limits":{"limits":[{"kind":"session","percent":90}]}}}"#
        XCTAssertThrowsError(try usage(Data(resultOnly.utf8), provider: .claude, at: now)) {
            XCTAssertEqual($0 as? CLIError, .noReport)
        }
    }

    func testErrorsAndTermination() async throws {
        for (mode, expected) in [("missing", CLIError.missing), ("auth", .noLogin),
                                 ("stall", .timeout), ("big", .oversized), ("bad", .malformed)] {
            for provider in [Provider.claude, .gemini] {
                let result = try await run(provider, mode: mode)
                guard case .failure(let error) = result else { return XCTFail(mode) }
                XCTAssertEqual(error, expected, mode)
            }
        }
    }

    func testStopDuringQuery() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let path = dir.appending(path: "stall")
        try Self.fake.write(to: path, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        let client = UsageClient(.claude, timeout: 8, home: dir.path)
        defer { client.stop() }
        client.receive = { _ in XCTFail("Consulta cancelada publicou resposta") }
        client.start(path.path)
        let pidFile = dir.appending(path: "pid")
        let deadline = Date().addingTimeInterval(5)
        while !fm.fileExists(atPath: pidFile.path) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8)))
        client.stop()
        for _ in 0..<50 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testAlternativeByLowestPeak() {
        let monitor = Monitor(demo: true)
        monitor.flags.formUnion(Provider.allCases.map(\.rawValue))
        func r(_ p: Provider, _ used: Double, _ minutes: Int = 300, _ age: Double = 0) -> Reading {
            Reading(p, minutes: minutes, used: used, reset: now.addingTimeInterval(3600),
                    time: now.addingTimeInterval(-age))
        }
        monitor.accept(.gemini, [r(.gemini, 25), r(.gemini, 33, 10080)])
        monitor.accept(.codex, [r(.codex, 2), r(.codex, 38, 10080)])
        XCTAssertEqual(monitor.alternative(.claude), .gemini)
        monitor.accept(.gemini, [r(.gemini, 20), r(.gemini, 23, 10080, 3900)])
        XCTAssertEqual(monitor.alternative(.claude), .codex)
        monitor.accept(.codex, [r(.codex, 15), r(.codex, 70, 10080)])
        XCTAssertNil(monitor.alternative(.claude))
        XCTAssertEqual(Provider.codex.cliKey, "cli")
        XCTAssertEqual(Set(Provider.allCases.map(\.cliKey)).count, 3)
    }

    private static let fake = #"""
#!/usr/bin/python3
import json, os, signal, sys, time
signal.alarm(8)
mode = os.path.basename(sys.argv[0])
assert os.getcwd() == "/" and os.environ["USER"] and os.environ["PATH"]
assert os.path.samefile(os.environ["HOME"], os.path.dirname(sys.argv[0]))
assert os.path.samefile("/dev/null", "/dev/fd/0")
with open(os.path.join(os.environ["HOME"], "pid"), "x") as f:
    f.write(str(os.getpid()))
claude = sys.argv[1] == "-p"
if claude:
    assert sys.argv[1:] == ["-p","/usage","--output-format","stream-json","--verbose","--strict-mcp-config","--setting-sources","","--no-session-persistence","--tools",""]
else:
    assert sys.argv[1:] == ["usage", "--json"]
if mode == "auth":
    print('{"type":"assistant","error":"authentication_failed"}' if claude else '{"status":"ERROR","error":{"code":"UNAUTHENTICATED"}}')
    sys.exit(1)
if mode == "stall":
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    time.sleep(7)
elif mode == "big": print("x"*1200000)
elif mode == "bad": print("invalid")
else:
    time.sleep(0.2)
    def secret(name): return "PRIVATE_" + name
    markers = {k:secret(k) for k in ("token","prompt","email","id","path")}
    print(markers, file=sys.stderr)
    if claude:
        print(json.dumps({"type":"system", **markers}))
        print(json.dumps({"type":"assistant","usage_report":{"session":markers,"extra_usage":secret("usage_report"),"rate_limits":{"limits":[
            {"kind":"session","percent":29,"resets_at":"2026-12-14T18:59:59.527821+00:00"},
            {"kind":"weekly_all","percent":86,"resets_at":"2026-12-15T14:59:59.527842+00:00"},
            {"kind":"weekly_scoped","percent":0,"scope":markers}]}}}))
        print(json.dumps({"type":"result","result":secret("result")}))
    else:
        print(json.dumps({"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
            {"name":"Gemini Models","description":secret("description"),"buckets":[
            {"id":"gemini-weekly","remaining_fraction":0.1199,"reset_time":"2026-12-15T10:26:50Z"},
            {"id":"gemini-5h","remaining_fraction":0.7373,"reset_time":"2026-12-14T16:12:24Z"}]},
            {"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","remaining_fraction":1},{"id":"3p-5h","remaining_fraction":1}]}]}}}))
"""#
}
