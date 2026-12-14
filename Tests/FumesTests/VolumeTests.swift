import SwiftData
import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class VolumeTests: XCTestCase {
    func testThirtyDays() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = History.cutoff(Date())
        let count = 30 * 24 * 12
        let windows = [300, 10080]
        try autoreleasepool {
            let config = ModelConfiguration(url: directory.appending(path: "quota.store"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: Entry.self, configurations: config)
            let context = container.mainContext
            context.autosaveEnabled = false
            for i in 0..<count {
                let date = start.addingTimeInterval(Double(i * 300))
                for minutes in windows {
                    let offset = (i * 5) % minutes
                    let sample = Reading(.claude, minutes: minutes, used: 100 * Double(offset) / Double(minutes),
                                         reset: date.addingTimeInterval(Double((minutes - offset) * 60)), time: date)
                    context.insert(Entry(sample, alerts: Alerts()))
                }
            }
            try context.save()
        }
        for _ in 0..<5 {
            try autoreleasepool {
                let before = ProcessInfo.processInfo.systemUptime
                let store = try Store(memory: false, directory: directory)
                let elapsed = ProcessInfo.processInfo.systemUptime - before
                XCTAssertEqual(store.entries.count, count * 2)
                XCTAssertEqual(store.lastClaude.map(\.minutes), windows)
                print(String(format: "Store (%d): %.2f ms", store.entries.count, elapsed * 1000))
                for latest in store.lastClaude {
                    let begin = ProcessInfo.processInfo.systemUptime
                    let h = store.history(latest, now: latest.time)
                    let seconds = ProcessInfo.processInfo.systemUptime - begin
                    XCTAssertEqual(h.days.compactMap(\.points).count, 30)
                    print(String(format: "History (%d min): %.2f ms", latest.minutes ?? 0, seconds * 1000))
                }
            }
        }
    }
}
