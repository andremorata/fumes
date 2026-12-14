import Foundation
import FumesCore
import SwiftData

@Model
final class Entry {
    var source: String
    var minutes: Int?
    var used: Double
    var reset: Date?
    var time: Date
    var alerts: Alerts

    init(_ sample: Reading, alerts: Alerts) {
        source = sample.provider.rawValue
        minutes = sample.minutes
        used = sample.used
        reset = sample.reset
        time = sample.time
        self.alerts = alerts
    }

    var sample: Reading? {
        guard let provider = Provider(rawValue: source) else { return nil }
        return Reading(provider, minutes: minutes, used: used, reset: reset, time: time)
    }
}

@MainActor
final class Store {
    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Fumes", directoryHint: .isDirectory)
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private(set) var entries: [(sample: Reading, alerts: Alerts)] = []

    init(memory: Bool, directory: URL = Store.folder) throws {
        let config = memory ? ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none) :
            ModelConfiguration(url: directory.appending(path: "quota.store"), cloudKitDatabase: .none)
        container = try ModelContainer(for: Entry.self, configurations: config)
        context.autosaveEnabled = false
        let rows = try context.fetch(FetchDescriptor<Entry>(sortBy: [SortDescriptor(\.time)]))
        entries = try rows.map { row in
            guard let sample = row.sample, sample.valid else { throw CocoaError(.fileReadCorruptFile) }
            return (sample, row.alerts)
        }
        try prune(at: Date())
    }

    func prune(at now: Date) throws {
        let cutoff = History.cutoff(now)
        guard entries.contains(where: { $0.sample.time < cutoff }) else { return }
        try context.delete(model: Entry.self, where: #Predicate { $0.time < cutoff })
        do { try context.save() } catch { context.rollback(); throw error }
        entries.removeAll { $0.sample.time < cutoff }
    }

    var lastClaude: [Reading] {
        [300, 10080].compactMap { minutes in
            entries.last { $0.sample.provider == .claude && $0.sample.minutes == minutes }?.sample
        }
    }

    func history(_ sample: Reading, now: Date) -> History {
        History(entries.map(\.sample), for: sample, now: now)
    }

    func add(_ sample: Reading, now: Date, thresholds: [Int] = [], risk: Bool = false,
             renewal: Bool = false) throws -> String? {
        guard sample.valid, sample.time <= now, sample.time >= History.cutoff(now) else { return nil }
        let last = entries.last { $0.sample.provider == sample.provider && $0.sample.minutes == sample.minutes }
        if let last, sample.time <= last.sample.time { return nil }
        let cycle = entries.last { $0.sample.sameCycle(sample) }
        var alerts = cycle?.alerts ?? Alerts()
        let recent = entries.reversed().lazy.map(\.sample).filter { $0.sameWindow(sample) }
            .prefix { sample.time.timeIntervalSince($0.time) <= 7200 }
        let warning = risk && !alerts.warned && History(Array(recent), for: sample, now: now).forecast != nil
        let previous = renewal && cycle == nil ? entries.last {
            $0.sample.sameWindow(sample) && $0.sample.reset != nil && $0.sample.current($0.sample.time)
        }?.sample : nil
        let message = alerts.evaluate(sample, previous: previous, thresholds: thresholds,
                                      risk: warning, renewal: renewal && cycle == nil, now: now)
        if message == nil, let last = last?.sample, sample.time.timeIntervalSince(last.time) < 300,
           sample.sameCycle(last) || sample.reset == last.reset { return nil }
        let entry = Entry(sample, alerts: alerts)
        context.insert(entry)
        do { try context.save() } catch { context.rollback(); throw error }
        entries.append((sample, alerts))
        return message
    }
}
