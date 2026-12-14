import AppKit
import FumesCore
import ServiceManagement
import UserNotifications

@MainActor
final class Monitor: ObservableObject {
    @Published var now = Date()
    @Published var values: [Provider: [Reading]] = [:]
    @Published var messages: [Provider: String] = [:]
    @Published var problem: String?
    @Published var login = false
    @Published var flags: Set<String> = []
    @Published var executables: [Provider: String] = [:]
    let demo: Bool
    private let defaults: UserDefaults?
    private(set) var store: Store?
    private let client = CodexClient()
    private let queries: [Provider: UsageClient] = [.claude: UsageClient(.claude), .gemini: UsageClient(.gemini)]
    private var timer: Timer?
    private var lastPrune = Date()

    init(demo: Bool) {
        self.demo = demo
        defaults = demo ? nil : .standard
        loadPreferences(defaults)
        do {
            if !demo {
                try FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            store = try Store(memory: demo)
        } catch {
            problem = L("History is unavailable. Check the data folder.")
        }
        if demo { return }
        login = SMAppService.mainApp.status == .enabled
        client.receive = { [weak self] in self?.received(.codex, $0) }
        for (p, query) in queries {
            query.receive = { [weak self] in self?.received(p, $0) }
        }
        for p in Provider.allCases where enabled(p) { configure(p) }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        timer?.tolerance = 1
    }

    func loadPreferences(_ defaults: UserDefaults?) {
        flags = Set(defaults?.stringArray(forKey: "flags") ?? ["70", "85", "95", "risco", "renovou"])
        for p in Provider.allCases {
            executables[p] = defaults?.string(forKey: p.cliKey) ?? ""
        }
    }

    func enabled(_ p: Provider) -> Bool { flags.contains(p.rawValue) }

    func set(_ key: String, _ on: Bool) {
        guard !demo else { return }
        if on { flags.insert(key) } else { flags.remove(key) }
        defaults?.set(Array(flags), forKey: "flags")
        if let p = Provider(rawValue: key) { configure(p) }
    }

    func toggleAlerts(_ on: Bool) {
        guard !demo else { return }
        if !on { set("alertas", false); return }
        Task {
            let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            set("alertas", allowed == true)
            if allowed != true { problem = L("Allow notifications in System Settings.") }
        }
    }

    func toggleLogin(_ on: Bool) {
        guard !demo else { return }
        Task {
            do {
                if on { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
                if SMAppService.mainApp.status == .requiresApproval {
                    problem = L("Allow the app to open at login under Login Items in System Settings.")
                }
            } catch { problem = L("macOS couldn’t update the login item.") }
            login = SMAppService.mainApp.status == .enabled
        }
    }

    func choose(_ path: String, for p: Provider) {
        guard !demo else { return }
        executables[p] = (path as NSString).abbreviatingWithTildeInPath
        defaults?.set(executables[p], forKey: p.cliKey)
        if enabled(p) { configure(p) }
    }

    func refresh(_ p: Provider) {
        guard !demo, enabled(p) else { return }
        if let query = queries[p] { query.refresh(executables[p] ?? "") }
        else if client.path == nil { configure(.codex) }
        else { client.refresh() }
    }

    func stop() {
        timer?.invalidate()
        client.stop()
        for query in queries.values { query.stop() }
    }

    private func configure(_ p: Provider) {
        messages[p] = nil
        if !enabled(p) {
            values[p] = nil
            if p == .codex { client.stop() } else { queries[p]?.stop() }
            return
        }
        if p == .claude, values[p] == nil { values[p] = store?.lastClaude }
        let path = executables[p] ?? ""
        if p == .codex { client.start(path) } else { queries[p]?.start(path) }
    }

    private func received(_ p: Provider, _ result: Result<[Reading], CLIError>) {
        switch result {
        case .success(let readings): accept(p, readings)
        case .failure(let error): messages[p] = error.localizedDescription
        }
    }

    private func update() {
        let date = Date()
        now = date
        if !Calendar.current.isDate(date, inSameDayAs: lastPrune) {
            do { try store?.prune(at: date); lastPrune = date }
            catch { problem = L("Couldn’t delete old history.") }
        }
    }

    func current(_ reading: Reading) -> Bool {
        reading.current(now) && messages[reading.provider] == nil
    }

    func accept(_ p: Provider, _ readings: [Reading]) {
        now = Date()
        if p == .claude {
            // /usage pode informar só uma janela. A outra conserva sua própria data.
            var merged = values[p] ?? store?.lastClaude ?? []
            for reading in readings {
                merged.removeAll { $0.sameWindow(reading) }
                merged.append(reading)
            }
            values[p] = merged.sorted { ($0.minutes ?? 0) < ($1.minutes ?? 0) }
        } else {
            values[p] = readings
        }
        messages[p] = values[p]?.isEmpty == true ? L("No quota data available.") : nil
        let enabled = flags.contains("alertas") && !demo
        for reading in readings {
            do {
                let limits = enabled ? [70, 85, 95].filter { flags.contains(String($0)) } : []
                if let text = try store?.add(reading, now: now, thresholds: limits,
                                             risk: enabled && flags.contains("risco"),
                                             renewal: enabled && flags.contains("renovou")) {
                    notify(reading, text)
                }
            } catch { problem = L("Couldn’t save usage history.") }
        }
    }

    func alternative(_ p: Provider) -> Provider? {
        let candidates = Provider.allCases.filter {
            $0 != p && enabled($0) && ($0 != .codex || !client.blocked) &&
            values[$0]?.allSatisfy(current) == true
        }
        return Alerts.alternative(to: p, readings: candidates.flatMap { values[$0] ?? [] }, now: now)
    }

    private func notify(_ reading: Reading, _ text: String) {
        let content = UNMutableNotificationContent()
        content.title = L("%@ · %@", reading.provider.displayName, reading.label)
        content.body = text
        if reading.used >= 70, let other = alternative(reading.provider) {
            content.body += " " + L("Consider switching to %@.", other.displayName)
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            if error != nil { Task { @MainActor in self?.problem = L("Couldn’t send the notification.") } }
        }
    }

    func showDemo() {
        flags.formUnion(Provider.allCases.map(\.rawValue))
        let day = Calendar.current.startOfDay(for: now)
        let end = day.addingTimeInterval(4 * 86400)
        for n in (1...20).reversed() {
            let morning = day.addingTimeInterval(Double(-n * 86400 + 32400))
            let delta = [4, 9, 7, 5, 10, 4, 6][n % 7]
            let reset = end.addingTimeInterval(-Double((n + 3) / 7) * 604800)
            let baseline = Double((n + 3) % 7)
            for step in 0...1 {
                let value = (6 - baseline) * 10 + Double(step * delta)
                let sample = Reading(.claude, minutes: 10080, used: value, reset: reset,
                                     time: morning.addingTimeInterval(Double(step * 1800)))
                _ = try? store?.add(sample, now: now)
            }
        }
        for (p, minutes, used, seconds) in [(Provider.claude, 300, 62.0, 6600.0),
                                          (.claude, 10080, 38, end.timeIntervalSince(now)),
                                          (.codex, 10080, 21, 432000),
                                          (.gemini, 300, 26.27, 7200),
                                          (.gemini, 10080, 88.01, 86400)] {
            let reset = now.addingTimeInterval(seconds)
            for step in (0...2).reversed() {
                let r = Reading(p, minutes: minutes, used: used - Double(step * 3), reset: reset,
                                time: now.addingTimeInterval(Double(-step * 1200 - (p == .claude && minutes == 300 ? 180 : 60))))
                _ = try? store?.add(r, now: now)
                if step == 0 { values[p, default: []].append(r) }
            }
        }
    }
}
