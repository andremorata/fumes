import Foundation

public struct Day: Identifiable {
    public let id: Date
    public let points: Double?
}

public struct History {
    public let days: [Day]
    public let forecast: Date?
    public let enoughForForecast: Bool

    public static func cutoff(_ now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now))!
    }

    public init(_ samples: [Reading], for latest: Reading, now: Date, calendar: Calendar = .current) {
        let start = Self.cutoff(now, calendar: calendar)
        let ordered = (samples + [latest]).filter {
            $0.sameWindow(latest) && $0.valid && $0.time >= start && $0.time <= now
        }.sorted { $0.time < $1.time }
        let dates = (0..<30).map { calendar.date(byAdding: .day, value: $0, to: start)! }
        var dayIndex = 0
        var totals = [Date: Double]()
        var run = [Reading]()
        var previous: Reading?
        var peak = 0.0
        for sample in ordered {
            if let old = previous, sample.time == old.time { continue }
            let same = previous.map { sample.sameCycle($0) } ?? false
            if !same { peak = 0 }
            while dayIndex + 1 < dates.count && sample.time >= dates[dayIndex + 1] { dayIndex += 1 }
            let day = dates[dayIndex]
            if let old = previous, same, let end = old.reset, sample.time < end, sample.current(sample.time) {
                let continuous = sample.time.timeIntervalSince(old.time) <= 3600
                if continuous || old.time >= day { totals[day, default: 0] += max(0, sample.used - peak) }
                if !continuous || sample.used < peak { run.removeAll() }
            } else {
                run.removeAll()
            }
            peak = max(peak, sample.used)
            run.append(sample)
            previous = sample
        }
        days = dates.map { Day(id: $0, points: totals[$0]) }
        guard latest.current(now), let reset = latest.reset, let minutes = latest.minutes else {
            enoughForForecast = false
            forecast = nil
            return
        }
        let elapsed: TimeInterval
        let gain: Double
        if minutes >= 1440 {
            elapsed = Double(minutes) * 60 - reset.timeIntervalSince(latest.time)
            gain = latest.used
            enoughForForecast = elapsed >= 86400
        } else {
            let recent = run.filter { latest.time.timeIntervalSince($0.time) <= 7200 }
            guard recent.count >= 3, recent.last == latest, let first = recent.first else {
                enoughForForecast = false
                forecast = nil
                return
            }
            elapsed = latest.time.timeIntervalSince(first.time)
            gain = latest.used - first.used
            enoughForForecast = elapsed >= 900 && gain > 0
        }
        guard enoughForForecast, gain > 0, latest.used < 100 else {
            forecast = nil
            return
        }
        let seconds = (100 - latest.used) * elapsed / gain
        let end = latest.time.addingTimeInterval(seconds)
        forecast = end > now && end < reset ? end : nil
    }

    public func average(_ period: Int) -> Double? {
        let points = days.dropLast().suffix(period).compactMap(\.points)
        guard points.count >= (period == 7 ? 3 : 10) else { return nil }
        return points.reduce(0, +) / Double(points.count)
    }

    public func comparison(_ period: Int) -> Double? {
        guard let today = days.last?.points, let mean = average(period) else { return nil }
        return today - mean
    }
}

public struct Alerts: Codable, Equatable {
    public var threshold = 0
    public var warned = false
    public var renewed = false
    public init() {}

    public mutating func evaluate(_ sample: Reading, previous: Reading?, thresholds: [Int],
                                  risk: Bool, renewal: Bool, now: Date) -> String? {
        guard sample.minutes != nil, sample.reset != nil, sample.current(now) else { return nil }
        let crossed = thresholds.filter { $0 > threshold && Double($0) <= sample.used }.max()
        let danger = risk && !warned
        let changed = renewal && !renewed && (previous.map { sample.renewed(after: $0) } ?? false)
        if let crossed { threshold = crossed }
        if danger { warned = true }
        if changed { renewed = true }
        let text = [changed ? L("Quota reset confirmed.") : nil,
                    crossed.map { L("Usage reached %@.", percent(Double($0))) },
                    danger ? L("You may reach the limit before it resets.") : nil]
            .compactMap { $0 }.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    public static func alternative(to provider: Provider, readings: [Reading], now: Date) -> Provider? {
        let groups = Dictionary(grouping: readings, by: \.provider)
        return Provider.allCases.compactMap { other -> (Provider, Double)? in
            guard other != provider, let group = groups[other],
                  group.allSatisfy({ $0.current(now) && $0.reset != nil && $0.minutes != nil }),
                  let peak = group.map(\.used).max(), peak < 70 else { return nil }
            return (other, peak)
        }.min { $0.1 < $1.1 }?.0
    }
}
