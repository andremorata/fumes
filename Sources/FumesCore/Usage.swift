import Foundation

// Um limite inválido de outro modelo não deve invalidar o grupo inteiro.
private struct Item<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) { value = try? T(from: decoder) }
}

private struct UsageEvent: Decodable {
    struct Report: Decodable {
        struct RateLimits: Decodable {
            struct Limit: Decodable {
                let kind: String?
                let percent: Double?
                let resets_at: String?
            }
            let limits: [Item<Limit>]?
        }
        let rate_limits: RateLimits?
    }
    struct Message: Decodable { let usage_report: Report? }
    struct Command: Decodable {
        struct Payload: Decodable {
            struct Group: Decodable {
                struct Bucket: Decodable {
                    let id: String?
                    let remaining_fraction: Double?
                    let reset_time: String?
                }
                let buckets: [Item<Bucket>]?
            }
            let groups: [Item<Group>]?
        }
        let name: String?
        let data: Payload?
    }
    struct Failure: Decodable {
        let code: String?
        let type: String?
    }
    let type: String?
    let status: String?
    let message: Message?
    let usage_report: Report?
    let command: Command?
    let loginRequired: Bool

    enum CodingKeys: CodingKey { case type, status, error, subtype, usage_report, message, command }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        let failure = try? c.decode(Failure.self, forKey: .error)
        let codes = [status, failure?.code, failure?.type, try? c.decode(String.self, forKey: .error),
                     try? c.decode(String.self, forKey: .subtype)]
        loginRequired = codes.compactMap { $0?.lowercased() }.contains {
            ["authentication_failed", "authentication_error", "unauthenticated", "not_logged_in",
             "login_required", "auth_required", "unauthorized", "not_authenticated", "authentication_required"].contains($0)
        }
        message = type == "assistant" ? try? c.decode(Message.self, forKey: .message) : nil
        usage_report = type == "assistant" ? try? c.decode(Report.self, forKey: .usage_report) : nil
        command = status == "SUCCESS" ? try? c.decode(Command.self, forKey: .command) : nil
    }
}

public func usage(_ data: Data, provider: Provider, at time: Date) throws -> [Reading] {
    let decoder = JSONDecoder()
    var values = [Int: Reading]()
    func add(_ minutes: Int, _ used: Double, _ iso: String?) throws {
        var reset: Date?
        if let iso {
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: iso.contains("."))
            guard let date = try? format.parse(iso) else { return }
            reset = date
        }
        let value = Reading(provider, minutes: minutes, used: used, reset: reset, time: time)
        guard value.valid else { return }
        guard values[minutes] == nil else { throw CLIError.malformed }
        values[minutes] = value
    }
    let records = provider == .claude ? data.split(separator: 10) : [data]
    for record in records {
        guard let event = try? decoder.decode(UsageEvent.self, from: record) else { throw CLIError.malformed }
        if event.loginRequired { throw CLIError.noLogin }
        switch provider {
        case .claude:
            let report = event.usage_report ?? event.message?.usage_report
            for item in report?.rate_limits?.limits ?? [] {
                guard let limit = item.value, let used = limit.percent else { continue }
                switch limit.kind {
                case "session": try add(300, used, limit.resets_at)
                case "weekly_all": try add(10080, used, limit.resets_at)
                default: continue
                }
            }
        case .gemini:
            guard event.status == "SUCCESS", event.command?.name == "usage" else { throw CLIError.commandFailed }
            for group in event.command?.data?.groups ?? [] {
                for item in group.value?.buckets ?? [] {
                    guard let bucket = item.value, let fraction = bucket.remaining_fraction, (0...1).contains(fraction) else { continue }
                    let used = (1 - fraction) * 100
                    switch bucket.id {
                    case "gemini-5h": try add(300, used, bucket.reset_time)
                    case "gemini-weekly": try add(10080, used, bucket.reset_time)
                    default: continue
                    }
                }
            }
        case .codex: throw CLIError.unsupported
        }
    }
    guard !values.isEmpty else { throw CLIError.noReport }
    return [300, 10080].compactMap { values[$0] }
}
