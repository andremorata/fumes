import XCTest
import FumesCore
@testable import Fumes

final class CoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1800018000)
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    private func sample(_ used: Double, _ offset: Double = 0, end: Double = 7200,
                        minutes: Int = 300, source: Provider = .claude) -> Reading {
        Reading(source, minutes: minutes, used: used,
                reset: now.addingTimeInterval(end), time: now.addingTimeInterval(offset))
    }

    func testDurationNotSlot() {
        let line = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":41,"windowDurationMins":10080},"secondary":{"usedPercent":12}}}}"#
        guard case .snapshot(let values, _) = codex(Data(line.utf8), pending: 2, at: now) else { return XCTFail() }
        XCTAssertEqual(values.map(\.label), [L("Weekly"), L("Unknown window length")])
        XCTAssertEqual(sample(3, minutes: 15).label, L("Window · %@ min", 15.formatted()))
    }

    func testBadAndPartialRPC() {
        let line = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":-1},"secondary":{"usedPercent":101}}}}"#
        XCTAssertEqual(codex(Data(line.utf8), pending: 2, at: now), .snapshot([]))
        XCTAssertEqual(codex(Data("!".utf8), pending: 2, at: now), .failed(.invalid))
        let update = #"{"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":56}}}}"#
        XCTAssertEqual(codex(Data(update.utf8), pending: nil, at: now), .refresh)
        XCTAssertEqual(codex(Data(line.utf8), pending: 3, at: now), .ignored)
    }

    func testCodexBucket() {
        let line = #"{"id":3,"result":{"ordinaryUsageAllowed":false,"rateLimits":{"limitId":"other","primary":{"usedPercent":99}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":25}}}}}"#
        guard case .snapshot(let items, let blocked) = codex(Data(line.utf8), pending: 3, at: now) else { return XCTFail() }
        XCTAssertEqual(items.map(\.used), [25])
        XCTAssertTrue(blocked)
    }

    func testExpiryAndJitter() {
        let old = sample(84, -100, end: 0)
        XCTAssertFalse(old.current(now))
        XCTAssertFalse(sample(4, -3601).current(now))
        XCTAssertTrue(old.sameCycle(sample(84, end: 120)))
        XCTAssertFalse(sample(85, end: 120).renewed(after: old))
        XCTAssertFalse(sample(5, -10, end: 18000).renewed(after: old))
        XCTAssertTrue(sample(5, end: 18000).renewed(after: old))
        XCTAssertEqual(sample(60).elapsed(now), 60)
    }

    func testForecast() {
        let final = sample(92)
        let values = [sample(72, -1200), sample(80, -600), final]
        let result = History(values, for: final, now: now)
        XCTAssertEqual(result.forecast, now.addingTimeInterval(480))
        XCTAssertNil(History(Array(values.suffix(2)), for: final, now: now).forecast)
        XCTAssertNil(History([sample(80, -90), sample(81, -60), final], for: final, now: now).forecast)
        XCTAssertNil(History(values, for: final, now: now.addingTimeInterval(7300)).forecast)
        XCTAssertNil(result.average(7))
        XCTAssertNil(result.comparison(30))
    }

    func testGapsAndResets() {
        let latest = sample(7, end: 17200)
        let inputs = [sample(10, -7200, end: -800), sample(85, -1500, end: -800),
                      sample(87, -1000, end: -780), sample(3, -500, end: 17200), latest]
        let history = History(inputs, for: latest, now: now, calendar: utc)
        XCTAssertEqual(history.days.compactMap(\.points).reduce(0,+), 81)
        XCTAssertNil(history.forecast)
    }

    func testOrderingDuplicatesAndCorrections() {
        let end = sample(60)
        let inputs = [end, sample(41, -120), sample(10, -300), sample(50, -180), end,
                      sample(1, -60, minutes: 10080), sample(5, -40, source: .codex)]
        XCTAssertEqual(History(inputs, for: end, now: now).days.compactMap(\.points).reduce(0,+), 50)
    }

    func testLocalMidnightAndRetention() {
        let midnight = utc.startOfDay(for: now)
        let offset = midnight.timeIntervalSince(now)
        let inputs = [sample(1, offset - 120, end: offset + 500),
                      sample(2, offset - 60, end: offset + 500), sample(5, offset, end: offset + 500)]
        let history = History(inputs, for: inputs[2], now: now, calendar: utc)
        XCTAssertEqual(history.days.suffix(2).compactMap(\.points), [1,3])
        var br = utc
        br.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        XCTAssertEqual(History(inputs, for: inputs[2], now: now, calendar: br).days.compactMap(\.points), [4])
        XCTAssertEqual(history.days.count, 30)
        XCTAssertEqual(history.days[0].id, midnight.addingTimeInterval(-29 * 86400))
    }

    func testMeansExcludeMissingDaysAndToday() {
        var inputs: [Reading] = []
        for i in 0...12 {
            let t = -Double(i * 86400)
            inputs += [sample(10, t - 60, end: t + 1200), sample(i == 0 ? 19 : 13, t, end: t + 1200)]
        }
        let h = History(inputs, for: inputs[1], now: now, calendar: utc)
        XCTAssertEqual(h.average(7), 3)
        XCTAssertEqual(h.average(30), 3)
        XCTAssertEqual(h.comparison(30), 6)
    }

    func testAlertsAndAlternative() {
        var marks = Alerts()
        let high = sample(96)
        XCTAssertEqual(marks.evaluate(high, previous: sample(60, -60), thresholds: [70,85,95],
                                      risk: true, renewal: true, now: now),
                                      L("Usage reached %@.", percent(95)) + " " + L("You may reach the limit before it resets."))
        XCTAssertNil(marks.evaluate(high, previous: high, thresholds: [70,85,95], risk: true, renewal: true, now: now))
        XCTAssertEqual(Alerts.alternative(to: .codex, readings: [sample(5)], now: now), .claude)
        for list in [[], [sample(5, -4000)], [sample(4, end: 0)], [sample(5), sample(100)], [sample(5, source: .codex)]] {
            XCTAssertNil(Alerts.alternative(to: .codex, readings: list, now: now))
        }
    }

    @MainActor func testInterleavedRetention() throws {
        let store = try Store(memory: true)
        let time = Date()
        let old = time.addingTimeInterval(-28 * 86400)
        _ = try store.add(Reading(.codex, minutes: 300, used: 1, reset: nil, time: time), now: time)
        _ = try store.add(Reading(.claude, minutes: 300, used: 2, reset: nil, time: old), now: time)
        try store.prune(at: time.addingTimeInterval(3 * 86400))
        XCTAssertEqual(store.entries.map { $0.sample.provider }, [.codex])
    }

    @MainActor func testPersistentAlertsAndPrune() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let time = Date()
        func value(_ offset: Double, _ end: Double, _ used: Double) -> Reading {
            Reading(.codex, minutes: 300, used: used, reset: time.addingTimeInterval(end), time: time.addingTimeInterval(offset))
        }
        let store = try Store(memory: false, directory: directory)
        XCTAssertNotNil(try store.add(value(-300, -30, 96), now: time.addingTimeInterval(-300), thresholds: [70,85,95]))
        let next = try Store(memory: false, directory: directory)
        XCTAssertNil(try next.add(value(-250, -15, 97), now: time.addingTimeInterval(-250), thresholds: [70,85,95]))
        XCTAssertNil(try next.add(value(-270, -25, 99), now: time))
        XCTAssertEqual(next.entries.count, 1)
        XCTAssertNil(try next.add(value(-5, -15, 97), now: time, thresholds: [70,85,95], renewal: true))
        XCTAssertEqual(try next.add(value(0, 17985, 5), now: time, renewal: true), L("Quota reset confirmed."))
        XCTAssertNil(try next.add(value(0, 17985, 5), now: time, renewal: true))
        try next.prune(at: time.addingTimeInterval(31 * 86400))
        XCTAssertTrue(next.entries.isEmpty)
        XCTAssertTrue(try Store(memory: false, directory: directory).entries.isEmpty)
    }
}
