import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class CompatibilityTests: XCTestCase {
    func testExistingPreferences() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let flags = ["Claude Code", "Codex", "Gemini (Antigravity)", "70", "85", "risco", "alertas", "renovou"]
        let file = directory.appending(path: "settings.plist")
        let prefs: NSDictionary = ["flags": flags, "cli": "/fake/codex", "cli.claude": "/fake/claude", "cli.agy": "/fake/agy"]
        try prefs.write(to: file)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let data = try Data(contentsOf: file)
        let saved = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain)
        let monitor = Monitor(demo: true)
        monitor.loadPreferences(defaults)
        XCTAssertEqual(monitor.flags, Set(flags))
        XCTAssertTrue(Provider.allCases.allSatisfy(monitor.enabled))
        XCTAssertEqual(monitor.executables, [.claude: "/fake/claude", .codex: "/fake/codex", .gemini: "/fake/agy"])
        XCTAssertEqual(Provider.allCases.map(\.rawValue), ["Claude Code", "Codex", "Gemini (Antigravity)"])
    }

    func testExistingStore() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let prior = try Store(memory: false, directory: dir)
            let time = Date().addingTimeInterval(-60)
            for provider in [Provider.claude, .codex] {
                let r = Reading(provider, minutes: 300, used: 82, reset: time.addingTimeInterval(10800), time: time)
                XCTAssertNotNil(try prior.add(r, now: time, thresholds: [70]))
            }
        }
        let store = try Store(memory: false, directory: dir)
        XCTAssertEqual(Set(store.entries.map { $0.sample.provider }), [.claude, .codex])
        XCTAssertEqual(store.entries.map { $0.sample.used }, [82, 82])
        XCTAssertEqual(store.entries.map { $0.alerts.threshold }, [70, 70])
        let now = Date()
        let new = Reading(.gemini, minutes: 300, used: 26, reset: nil, time: now)
        _ = try store.add(new, now: now)
        let reopened = try Store(memory: false, directory: dir)
        XCTAssertEqual(reopened.entries.count, 3)
        XCTAssertEqual(reopened.entries.last?.sample, new)
    }
}
