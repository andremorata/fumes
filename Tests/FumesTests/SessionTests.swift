import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class SessionTests: XCTestCase {
    private let now = Date()

    private func value(_ used: Double, _ offset: Double, minutes: Int = 300,
                       end: Double = 7200, provider: Provider = .claude) -> Reading {
        Reading(provider, minutes: minutes, used: used, reset: now.addingTimeInterval(end),
                time: now.addingTimeInterval(offset))
    }

    func testPartialCLIUpdate() {
        let monitor = Monitor(demo: true)
        let weekly = value(35, -900, minutes: 10080)
        monitor.accept(.claude, [value(20, -900), weekly])
        let fresh = value(21, 0)
        monitor.accept(.claude, [fresh])
        XCTAssertEqual(monitor.values[.claude], [fresh, weekly])
        XCTAssertEqual(monitor.store?.entries.count, 3)
        monitor.accept(.codex, [value(40, -300, provider: .codex)])
        monitor.accept(.codex, [value(38, 0, provider: .codex)])
        XCTAssertEqual(monitor.values[.codex]?.first?.used, 38)
    }

    func testSamplingKeepsLiveValueForecastAndAlerts() throws {
        let monitor = Monitor(demo: true)
        let store = try XCTUnwrap(monitor.store)
        for n in 0...182 {
            monitor.accept(.claude, [value(40 + Double(n) / 8, Double(n * 5 - 920))])
        }
        let live = value(62.75, -10)
        XCTAssertEqual(store.entries.count, 4)
        XCTAssertEqual(monitor.values[.claude], [live])
        XCTAssertNotNil(store.history(live, now: now).forecast)
        let correction = value(62.6, -8)
        monitor.accept(.claude, [correction])
        XCTAssertEqual(monitor.values[.claude], [correction])
        XCTAssertNotNil(try store.add(value(63, -5), now: now, risk: true))
        XCTAssertEqual(try store.add(value(96, -4), now: now, thresholds: [70,85,95]), L("Usage reached %@.", percent(95)))
        XCTAssertNil(try store.add(value(97, 0), now: now, thresholds: [70,85,95]))
        XCTAssertEqual(store.entries.count, 6)
    }

    func testWeeklyUsesCycleAfterOneDay() throws {
        let burst = [value(32, -2400, minutes: 10080, end: 302400),
                     value(35, -1200, minutes: 10080, end: 302400),
                     value(38, 0, minutes: 10080, end: 302400)]
        let weekly = History(burst, for: burst[2], now: now)
        XCTAssertTrue(weekly.enoughForForecast)
        XCTAssertNil(weekly.forecast)
        let store = try Store(memory: true)
        for r in burst { XCTAssertNil(try store.add(r, now: now, risk: true)) }
        let early = value(75, 0, minutes: 10080, end: 518401)
        XCTAssertFalse(History([early], for: early, now: now).enoughForForecast)
        let high = value(50, 0, minutes: 10080, end: 518400)
        XCTAssertEqual(History([high], for: high, now: now).forecast, now.addingTimeInterval(86400))
        let daily = value(98, 0, minutes: 1440, end: 60)
        XCTAssertFalse(History([daily], for: daily, now: now).enoughForForecast)
    }

    func testLongGapUsesLocalDayButBreaksShortForecast() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let end = calendar.startOfDay(for: now).addingTimeInterval(2 * 3600)
        let times = [-6000, -900, 0]
        let samples = zip(times, [12.0, 60.0, 80.0]).map { t, used in
            Reading(.claude, minutes: 300, used: used, reset: end.addingTimeInterval(7200),
                    time: end.addingTimeInterval(Double(t)))
        }
        let local = History(samples, for: samples[2], now: end, calendar: calendar)
        XCTAssertEqual(local.days.last?.points, 68)
        XCTAssertFalse(local.enoughForForecast)
        calendar.timeZone = TimeZone(secondsFromGMT: -3600)!
        let acrossMidnight = History(samples, for: samples[2], now: end, calendar: calendar)
        XCTAssertEqual(acrossMidnight.days.last?.points, 20)
    }
}
