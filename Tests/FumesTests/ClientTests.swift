import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class ClientTests: XCTestCase {
    private func run(_ mode: String, real: String? = nil) async throws -> [Result<[Reading], CLIError>] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let home = root.appending(path: "isolado")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let fake = root.appending(path: mode)
        if real == nil {
            try Self.server.write(to: fake, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        }
        // A inicialização do Python conta no prazo. Os travamentos simulados duram 7 s.
        let client = CodexClient(timeout: real == nil ? 5 : 8, isolatedHome: home)
        defer { client.stop() }
        var results: [Result<[Reading], CLIError>] = []
        client.receive = { results.append($0) }
        client.start(real ?? fake.path)
        let until = Date().addingTimeInterval(12)
        while results.count < (mode == "update" ? 2 : 1) && Date() < until {
            try await Task.sleep(for: .milliseconds(50))
        }
        client.stop()
        if real == nil {
            if mode == "stall" || mode == "stallRead" {
                XCTAssertTrue(fm.fileExists(atPath: home.appending(path: "stalled").path), mode)
            }
            let pid = try XCTUnwrap(Int32(String(contentsOf: home.appending(path: "pid"), encoding: .utf8)))
            XCTAssertEqual(kill(pid, 0), -1)
            XCTAssertEqual(errno, ESRCH)
        }
        if mode == "update" {
            let store = try Store(memory: false, directory: home)
            for result in results {
                for value in try result.get() { _ = try store.add(value, now: Date()) }
            }
            for url in try fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isRegularFileKey])
                where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                let data = try Data(contentsOf: url)
                for key in ["prompt", "path", "email", "token", "id"] {
                    XCTAssertNil(data.range(of: Data(("PRIVATE_" + key).utf8)))
                }
            }
        }
        return results
    }

    func testMissing() {
        let client = CodexClient()
        var error: CLIError?
        client.receive = { if case .failure(let value) = $0 { error = value } }
        client.start("/nonexistent-fumes/codex")
        XCTAssertEqual(error, .missing)
        XCTAssertNil(client.path)
    }

    func testHandshakeAndSparseEvent() async throws {
        let results = try await run("update")
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(try results.map { try $0.get().map(\.used) }, [[21, 12], [22, 12]])
    }

    func testFailures() async throws {
        for (mode, expected) in [("unsupported", CLIError.unsupported), ("login", .login), ("invalid", .invalid),
                                 ("stall", .timeout), ("stallRead", .timeout)] {
            let result = try await run(mode)
            guard case .failure(let error) = result.first else { return XCTFail(mode) }
            XCTAssertEqual(error, expected, mode)
        }
    }

    func testOfficialLoggedOut() async throws {
        guard let cli = ProcessInfo.processInfo.environment["FUMES_TEST_CLI"] else {
            throw XCTSkip("Indique o binário oficial em FUMES_TEST_CLI para o teste isolado.")
        }
        let result = try await run("official", real: cli)
        guard case .failure(let error) = result.first else { return XCTFail("Esperava CLI sem login") }
        XCTAssertEqual(error, .login)
    }

    private static let server = #"""
#!/usr/bin/python3
import json, os, signal, sys, time
signal.alarm(12)
mode = os.path.basename(sys.argv[0])
with open("pid", "x") as f:
    f.write(str(os.getpid()))
def get(method):
    req = json.loads(input())
    assert req["method"] == method
    if method == "initialize":
        info = req["params"]["clientInfo"]
        assert info["name"] == "fumes" and info["version"]
    return req.get("id")
def send(obj):
    print(json.dumps(obj), flush=True)
def hang():
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    open("stalled", "x").close()
    time.sleep(7)
first = get("initialize")
if mode == "stall": hang()
send({"id":first, "result":{"userAgent":"fake"}})
get("initialized")
i = get("account/rateLimits/read")
if mode == "stallRead": hang()
if mode == "invalid": print("???", flush=True)
elif mode == "login": send({"id":i, "error":{"code":-32000,"message":"login required"}})
elif mode == "unsupported": send({"id":i,"error":{"code":-32601,"message":"unknown method"}})
else:
    markers = {k: "PRIVATE_" + k for k in ("prompt", "path", "email", "token", "id")}
    print(markers, file=sys.stderr, flush=True)
    for n in (21,22):
        limits = {"primary":{"usedPercent":n, "windowDurationMins":10080},
                  "secondary":{"usedPercent":12, "windowDurationMins":300}}
        send({"id":i,"result":{"rateLimits":limits, **markers}})
        if n == 21:
            send({"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":22}}}})
            i = get("account/rateLimits/read")
sys.stdin.read()
"""#
}
