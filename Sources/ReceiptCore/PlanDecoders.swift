import Foundation

// The CLIs and Gateway use different JSON types for decimals and timestamps.
// Validate before formatting. Decimal(string:) alone also accepts numeric prefixes.
private struct Quantity: Decodable {
    let amount: Decimal
    static func parse(_ text: String) throws -> Decimal {
        guard text.utf8.count <= 40,
            text.range(of: #"\A[0-9]+(?:\.[0-9]+)?\z"#, options: .regularExpression) != nil,
            let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), amount.isFinite
        else {
            throw PlanError.invalid
        }
        return amount
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let number = try? value.decode(Decimal.self) {
            amount = number
        } else {
            let text = try value.decode(String.self)
            amount = try Self.parse(text)
        }
        guard amount.isFinite, amount >= 0 else { throw PlanError.invalid }
    }
}

private struct Timestamp: Decodable {
    let date: Date?
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let seconds = try? value.decode(Int64.self) {
            guard seconds < 253_402_300_800 else { throw PlanError.invalid }
            date = seconds > 0 ? Date(timeIntervalSince1970: Double(seconds)) : nil
            return
        }
        let text = try value.decode(String.self)
        let format = ISO8601DateFormatter()
        format.formatOptions.insert(.withFractionalSeconds)
        guard let parsed = format.date(from: text) ?? ISO8601DateFormatter().date(from: text) else {
            throw PlanError.invalid
        }
        date = parsed.timeIntervalSince1970 > 0 ? parsed : nil
    }
}

extension UsageSnapshot {
    mutating func decodeWindows(_ data: Data, for source: PlanID) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        if origin == .file && source != .vercel,
            let imported = try CodexBarReport.match(data, provider: source, decoder: decoder)
        {
            windows = try imported.windows()
            reportedAt = imported.updatedAt?.date
            return
        }
        switch source {
        case .codex:
            let reply = try decoder.decode(CodexReply.self, from: data)
            let result = reply.result ?? reply.direct
            guard let limits = result.rateLimitsByLimitId?["codex"] ?? result.rateLimits else {
                throw PlanError.invalid
            }
            restricted = result.ordinaryUsageAllowed == false || limits.spendControlReached == true
            windows = try limits.windows()
            if let tier = limits.planType?.lowercased(),
                ["free", "plus", "pro", "business", "enterprise", "team", "edu", "go", "prolite"].contains(
                    tier)
            {
                plan += " " + (tier == "prolite" ? "Pro" : tier.capitalized)
            }
        case .antigravity:
            let usage = try decoder.decode(AGYReply.self, from: data)
            guard let groups = usage.command?.data.groups ?? usage.groups else { throw PlanError.invalid }
            windows = try groups.enumerated().flatMap { index, group in
                try group.buckets.enumerated().compactMap {
                    $1.disabled == true ? nil : try $1.window(index, $0, group.name)
                }
            }
        case .vercel:
            let reply = try decoder.decode(Gateway.self, from: data)
            guard let pass = reply.tokenPass else { throw PlanError.noPass }
            windows = try pass.windows()
        }
    }
}

private struct CodexReply: Decodable {
    struct Result: Decodable {
        let ordinaryUsageAllowed: Bool?
        let rateLimits: Limits?
        let rateLimitsByLimitId: [String: Limits]?
    }
    let result: Result?
    let direct: Result

    private enum CodingKeys: CodingKey { case result }
    init(from decoder: Decoder) throws {
        result = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Result.self, forKey: .result)
        direct = try Result(from: decoder)
    }
    struct Limits: Decodable {
        let planType: String?
        let spendControlReached: Bool?
        let primary, secondary: Rate?
        let credits: Credits?
        let individualLimit: Individual?
        struct Rate: Decodable {
            let usedPercent: Quantity
            let windowDurationMins: Int?
            let resetsAt: Timestamp?
        }
        struct Credits: Decodable {
            let hasCredits, unlimited: Bool?
            let balance: Quantity?
        }
        struct Individual: Decodable {
            let unit: String?
            let used: Quantity
            let limit: String
            let resetsAt: Timestamp?
        }

        func windows() throws -> [UsageWindow] {
            var result = [UsageWindow]()
            for (id, rate) in [("primary", primary), ("secondary", secondary)] {
                guard let rate else { continue }
                guard rate.usedPercent.amount <= 100, (rate.windowDurationMins ?? 1) > 0 else {
                    throw PlanError.invalid
                }
                result.append(
                    UsageWindow(
                        id: id, kind: .rolling, resetsAt: rate.resetsAt?.date,
                        fractionUsed: rate.usedPercent.amount / 100,
                        descriptor: .interval(minutes: rate.windowDurationMins, group: nil)))
            }
            if let individualLimit, individualLimit.limit != "unlimited",
                ["usd", "credit"].contains(individualLimit.unit ?? "credit")
            {
                let cap = try Quantity.parse(individualLimit.limit)
                guard cap > 0 else { throw PlanError.invalid }
                let unit: UnitOfUse = individualLimit.unit == "usd" ? .money("USD") : .credits
                result.append(
                    UsageWindow(
                        id: "individual", kind: .fixed, resetsAt: individualLimit.resetsAt?.date,
                        used: Measure(individualLimit.used.amount, unit), limit: Measure(cap, unit),
                        remaining: Measure(max(0, cap - individualLimit.used.amount), unit),
                        descriptor: .individual))
            }
            if let credits, credits.unlimited != true, credits.hasCredits != false,
                let balance = credits.balance
            {
                result.append(
                    UsageWindow(
                        id: "credits", kind: .lifetime,
                        remaining: Measure(balance.amount, .credits), descriptor: .credits))
            }
            return result
        }
    }
}

private struct AGYReply: Decodable {
    let command: Command?
    let groups: [Group]?
    struct Command: Decodable {
        struct Payload: Decodable { let groups: [Group] }
        let data: Payload
    }
    struct Group: Decodable {
        let name: String
        let buckets: [Bucket]
    }
    struct Bucket: Decodable {
        let window: String
        let remainingFraction, remainingAmount: Quantity?
        let disabled: Bool?
        let resetTime: Timestamp?

        func window(_ groupIndex: Int, _ index: Int, _ name: String) throws -> UsageWindow {
            let minutes: Int?
            switch window {
            case "weekly", "7d": minutes = 10080
            case "daily", "24h": minutes = 1440
            case "5h", "five_hour": minutes = 300
            default: minutes = nil
            }
            guard (remainingFraction?.amount ?? 0) <= 1 else { throw PlanError.invalid }
            return UsageWindow(
                id: "\(groupIndex)/\(index)", kind: .rolling, resetsAt: resetTime?.date,
                remaining: remainingAmount.map { Measure($0.amount, .units) },
                fractionUsed: remainingFraction.map { 1 - $0.amount },
                descriptor: .interval(minutes: minutes, group: sanitized(name, limit: 32)))
        }
    }
}

// Intentionally ignore balance and total_used. They describe Gateway credits,
// which are independent of the Token Pass allowance.
private struct Gateway: Decodable {
    let tokenPass: Pass?
    private enum CodingKeys: CodingKey { case tokenPass }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard values.contains(.tokenPass) else { throw PlanError.invalid }
        tokenPass = try values.decodeIfPresent(Pass.self, forKey: .tokenPass)
    }
    struct Pass: Decodable {
        let remaining: Quantity?
        let resetsAt: Timestamp?
        let window: Window?

        private enum CodingKeys: CodingKey { case remaining, resetsAt, window }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            window = try values.decodeIfPresent(Window.self, forKey: .window)
            guard values.contains(.remaining) || window != nil else { throw PlanError.invalid }
            remaining = try values.decodeIfPresent(Quantity.self, forKey: .remaining)
            resetsAt = try values.decodeIfPresent(Timestamp.self, forKey: .resetsAt)
        }

        struct Window: Decodable {
            let limit, used: Quantity
            let startedAt, resetsAt: Timestamp?
            let awaitingFirstUse: Bool

            private enum CodingKeys: CodingKey { case limit, used, startedAt, resetsAt }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                limit = try values.decode(Quantity.self, forKey: .limit)
                used = try values.decode(Quantity.self, forKey: .used)
                startedAt = try values.decodeIfPresent(Timestamp.self, forKey: .startedAt)
                resetsAt = try values.decodeIfPresent(Timestamp.self, forKey: .resetsAt)
                awaitingFirstUse =
                    used.amount == 0 && values.contains(.startedAt) && startedAt == nil
                    && values.contains(.resetsAt) && resetsAt == nil
            }
        }

        func windows() throws -> [UsageWindow] {
            var result = [UsageWindow]()
            if let window {
                guard window.limit.amount > 0 else { throw PlanError.invalid }
                result.append(
                    UsageWindow(
                        id: "pass-window", kind: .fixed, start: window.startedAt?.date,
                        resetsAt: window.resetsAt?.date, used: Measure(window.used.amount),
                        limit: Measure(window.limit.amount), descriptor: .interval(minutes: 300, group: nil),
                        awaitingFirstUse: window.awaitingFirstUse))
            }
            result.append(
                UsageWindow(
                    id: "pass-month", kind: .billingMonth, resetsAt: resetsAt?.date,
                    remaining: remaining.map { Measure($0.amount) }, descriptor: .monthly))
            return result
        }
    }
}

/// Offline interoperability with CodexBar's JSON command. Only decode usage
/// fields. Account identity, cookies and provider-specific extras stay out.
private struct CodexBarReport: Decodable {
    let primary, secondary, tertiary: Limit?
    let updatedAt: Timestamp?

    struct Limit: Decodable {
        let usedPercent: Quantity
        let windowMinutes: Int?
        let resetsAt: Timestamp?
    }

    static func match(_ data: Data, provider: PlanID, decoder: JSONDecoder) throws -> Self? {
        // Select the account before decoding its usage. Other providers can
        // have incompatible schemas, even in an otherwise valid export.
        typealias Record = [String: Any]
        let document = try JSONSerialization.jsonObject(with: data)
        let reports: [Record]
        if let array = document as? [Record] {
            reports = array
        } else if let single = document as? Record, single["provider"] != nil {
            reports = [single]
        } else {
            return nil
        }
        let matches = reports.filter { ($0["provider"] as? String)?.lowercased() == provider.rawValue }
        // Choosing an arbitrary account would attribute its quota to another one.
        guard matches.count == 1, let usage = matches.first?["usage"] as? Record else {
            throw PlanError.invalid
        }
        return try decoder.decode(Self.self, from: JSONSerialization.data(withJSONObject: usage))
    }

    func windows() throws -> [UsageWindow] {
        let limits = [("primary", primary), ("secondary", secondary), ("tertiary", tertiary)]
        let intervals = limits.compactMap { $0.1?.windowMinutes }
        return try limits.enumerated().compactMap { index, entry in
            let (name, limit) = entry
            guard let limit else { return nil }
            guard limit.usedPercent.amount <= 100, (limit.windowMinutes ?? 1) > 0 else {
                throw PlanError.invalid
            }
            let unique =
                limit.windowMinutes.map { minutes in intervals.filter { $0 == minutes }.count == 1 } ?? false
            return UsageWindow(
                id: name, kind: .rolling, resetsAt: limit.resetsAt?.date,
                fractionUsed: limit.usedPercent.amount / 100,
                descriptor: .interval(minutes: limit.windowMinutes, group: unique ? nil : "#\(index + 1)"))
        }
    }
}
