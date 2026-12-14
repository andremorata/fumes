import Foundation

public enum Provider: String, CaseIterable {
    case claude = "Claude Code"
    case codex = "Codex"
    case gemini = "Gemini (Antigravity)"

    public var displayName: String {
        switch self {
        case .claude: return L("Claude Code")
        case .codex: return L("Codex")
        case .gemini: return L("Gemini (Antigravity)")
        }
    }

    public var command: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "agy"
        }
    }

    public var cliKey: String { self == .codex ? "cli" : "cli." + command }
}

public struct Reading: Equatable {
    public let provider: Provider
    public let minutes: Int?
    public let used: Double
    public let reset: Date?
    public let time: Date

    public init(_ provider: Provider, minutes: Int?, used: Double, reset: Date?, time: Date) {
        self.provider = provider
        self.minutes = minutes
        self.used = used
        self.reset = reset
        self.time = time
    }

    public var label: String {
        switch minutes {
        case 300: return L("Session · %@h", 5.formatted())
        case 10080: return L("Weekly")
        case .some(let n): return L("Window · %@ min", n.formatted())
        case nil: return L("Unknown window length")
        }
    }

    public var valid: Bool {
        (0...100).contains(used) && (minutes ?? 1) > 0 &&
            (reset.map { (1...253402300799).contains($0.timeIntervalSince1970) } ?? true)
    }

    public func current(_ now: Date) -> Bool {
        valid && time <= now && now.timeIntervalSince(time) <= 3600 && (reset == nil || reset! > now)
    }

    public func elapsed(_ now: Date) -> Double? {
        guard let reset, let minutes, current(now) else { return nil }
        let fraction = 1 - reset.timeIntervalSince(now) / (Double(minutes) * 60)
        return (0...1).contains(fraction) ? fraction * 100 : nil
    }

    public func sameWindow(_ other: Reading) -> Bool {
        provider == other.provider && minutes != nil && minutes == other.minutes
    }

    public func sameCycle(_ other: Reading) -> Bool {
        guard sameWindow(other), let reset, let end = other.reset else { return false }
        return abs(reset.timeIntervalSince(end)) <= 120
    }

    public func renewed(after old: Reading) -> Bool {
        guard sameWindow(old), let end = old.reset, let reset, let minutes else { return false }
        return old.time < end && time >= end && time < reset && reset.timeIntervalSince(end) > 120
            && reset.addingTimeInterval(-Double(minutes) * 60) >= end.addingTimeInterval(-120)
    }
}

public enum RPCEvent: Equatable {
    case initialized, snapshot([Reading], blocked: Bool = false), refresh, ignored
    case failed(CLIError)
}

public enum CLIError: LocalizedError, Equatable {
    case missing, noReport, noLogin, commandFailed, oversized, malformed
    case login, unsupported, timeout, invalid, stopped, denied

    public var errorDescription: String? {
        switch self {
        case .missing: return L("CLI not found. Choose the executable in Settings.")
        case .noReport: return L("This version of the CLI doesn’t report quotas.")
        case .noLogin: return L("Sign in using the official CLI.")
        case .commandFailed: return L("Couldn’t retrieve usage from the CLI.")
        case .oversized: return L("The CLI response exceeded %@ MiB.", 1.formatted())
        case .malformed: return L("The CLI returned an invalid response.")
        case .login: return L("Sign in to Codex with a supported account.")
        case .unsupported: return L("This version doesn’t support quota checks.")
        case .timeout: return L("The request timed out.")
        case .invalid: return L("Codex returned an invalid response.")
        case .stopped: return L("Lost connection to Codex.")
        case .denied: return L("Usage is unavailable. Check your account in Codex.")
        }
    }
}

private struct RPC: Decodable {
    struct Failure: Decodable { let code: Int; let message: String }
    struct Window: Decodable {
        let usedPercent: Int
        let windowDurationMins: Int?
        let resetsAt: Int64?
    }
    struct Limits: Decodable {
        let limitId: String?
        let spendControlReached: Bool?
        let primary: Window?
        let secondary: Window?
        enum CodingKeys: CodingKey { case limitId, primary, secondary, spendControlReached }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            spendControlReached = try c.decodeIfPresent(Bool.self, forKey: .spendControlReached)
            limitId = try c.decodeIfPresent(String.self, forKey: .limitId)
            primary = try? c.decode(Window.self, forKey: .primary)
            secondary = try? c.decode(Window.self, forKey: .secondary)
        }
    }
    struct Result: Decodable {
        let ordinaryUsageAllowed: Bool?
        let userAgent: String?
        let rateLimits: Limits?
        struct Buckets: Decodable { let codex: Limits? }
        let rateLimitsByLimitId: Buckets?
    }
    let id: Int?
    let method: String?
    let error: Failure?
    let result: Result?
}

public func codex(_ line: Data, pending: Int?, at time: Date) -> RPCEvent {
    guard let rpc = try? JSONDecoder().decode(RPC.self, from: line) else { return .failed(.invalid) }
    // O evento é esparso. Releia o conjunto antes de atualizar os horários.
    if rpc.method == "account/rateLimits/updated" { return .refresh }
    guard rpc.method == nil, let pending, rpc.id == pending else { return .ignored }
    if let error = rpc.error {
        if error.code == -32601 { return .failed(.unsupported) }
        let message = error.message.lowercased()
        if ["login", "log in", "sign in", "authenticat", "requires chatgpt", "not logged"].contains(where: message.contains) {
            return .failed(.login)
        }
        return .failed(.denied)
    }
    guard let result = rpc.result else { return .failed(.invalid) }
    if pending == 1 { return result.userAgent != nil ? .initialized : .failed(.invalid) }
    guard let limits = result.rateLimitsByLimitId?.codex ?? result.rateLimits else { return .failed(.invalid) }
    guard limits.limitId == nil || limits.limitId == "codex" else { return .snapshot([]) }
    let readings = [limits.primary, limits.secondary].compactMap { window -> Reading? in
        guard let window else { return nil }
        let reset = window.resetsAt.map { Date(timeIntervalSince1970: Double($0)) }
        let value = Reading(.codex, minutes: window.windowDurationMins, used: Double(window.usedPercent), reset: reset, time: time)
        return value.valid ? value : nil
    }
    if readings.count == 2 && readings[0].minutes == readings[1].minutes { return .failed(.invalid) }
    return .snapshot(readings, blocked: result.ordinaryUsageAllowed == false || limits.spendControlReached == true)
}
