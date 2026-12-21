import Foundation

package enum Scenario: String, Codable, CaseIterable, Sendable {
    case standard, threshold, midnight
    case noQuota = "no-quota"
    case offline, failure
    package var title: String {
        switch self {
        case .standard: return L10n.text("标准演示", "Standard demo")
        case .threshold: return L10n.text("临界提醒", "Threshold alert")
        case .midnight: return L10n.text("跨日", "Across midnight")
        case .noQuota: return L10n.text("无额度", "No quota")
        case .offline: return L10n.text("离线", "Offline")
        case .failure: return L10n.text("加载失败", "Loading error")
        }
    }
    package var fault: Bool { self == .offline || self == .failure }
}

package struct MockClock: Codable, Sendable {
    package var fixed: Date?
    package var now: Date { fixed ?? Date() }

    package init(_ at: Date? = nil) { fixed = at }

    package mutating func jump(_ seconds: Double) { fixed = now.addingTimeInterval(seconds) }
}

private let names = ["Pixel Owl", "Code Finch", "Ink Fox", "Note Bee"]
private let hourlyWeights = [
    3, 1, 0, 0, 0, 1, 0, 1, 6, 14, 22, 18, 5, 8, 16, 26, 20, 13, 4, 14, 23, 15, 8, 5,
]
private let dayWeights = [
    11, 3, 22, 17, 18, 7, 5, 16, 21, 0, 26, 32, 10, 4, 14, 19, 22, 7, 28, 24, 2, 0, 13, 8, 18, 30, 26, 7, 9,
    24, 14,
]

private func usd(_ cents: Int) -> Decimal { Decimal(cents) / 100 }

private struct Totals {
    var tools = [Int](repeating: 0, count: names.count)
    var extra = 0
    var tokens: Int64 = 0
    var completed = 0
    var cents: Int { tools.reduce(0, +) }

    static func threshold(_ cents: Int) throws -> Totals {
        let tokensPerCent = 1000
        guard cents >= 0, cents <= Int.max / tokensPerCent else { throw UsageError.invalid }
        return Totals(
            tools: allocate(cents, [58, 23, 13, 6]), tokens: Int64(cents * tokensPerCent), completed: 10)
    }

    mutating func add(_ other: Self) {
        for i in tools.indices { tools[i] += other.tools[i] }
        extra += other.extra
        tokens += other.tokens
        completed += other.completed
    }

    func piece(_ n: Int, _ d: Int) -> Self {
        Self(
            tools: tools.map { $0 * n / d }, extra: extra * n / d, tokens: tokens * Int64(n) / Int64(d),
            completed: completed * n / d)
    }

    mutating func subtract(_ before: Self) throws {
        for i in tools.indices {
            guard tools[i] >= before.tools[i] else { throw UsageError.invalid }
            tools[i] -= before.tools[i]
        }
        guard extra >= before.extra, tokens >= before.tokens, completed >= before.completed else {
            throw UsageError.invalid
        }
        extra -= before.extra
        tokens -= before.tokens
        completed -= before.completed
    }
}
// Partition a frozen quantity by cumulative weight, preserving both the column and row sums.
private func distribute(_ source: Totals, _ amounts: [Int]) -> [Totals] {
    var left = source.tools
    let tokens = allocate(Int(source.tokens), amounts)
    let extra = allocate(source.extra, amounts)
    let counts = allocate(source.completed, amounts)
    var result = [Totals]()
    for i in amounts.indices {
        var n = amounts[i]
        var r = Totals(extra: extra[i], tokens: Int64(tokens[i]), completed: counts[i])
        for j in left.indices {
            let sum = left[j...].reduce(0, +)
            let part = sum > 0 ? min(left[j], (left[j] * n + sum / 2) / sum) : 0
            r.tools[j] = part
            left[j] -= part
            n -= part
        }
        result.append(r)
    }
    return result
}

/// Frozen example ledger. Its timestamps are local wall times in the selected
/// provider zone, so changing the zone cannot put future events on a receipt.
private enum DemoSchedule {
    static let year = 2026
    static let month = 12
    static let day = 22
    static let priorMonthlyCents = [7: 8621, 8: 17555, 9: 13435, 10: 35900, 11: 28871]
    static let history: [Totals] = {
        let past = Totals(tools: [16502, 4957, 1981, 859], extra: 800, tokens: 107_852_923, completed: 354)
        return distribute(past, allocate(past.cents, Array(dayWeights.prefix(day - 1))))
    }()

    private static let opening: [Totals] = {
        let before = Totals(tools: [1566, 574, 205, 83], extra: 254, tokens: 11_584_032, completed: 26)
        // Each full hour from midnight, followed by 16:00–16:20.
        return distribute(before, [53, 18, 0, 0, 0, 18, 0, 18, 107, 251, 393, 322, 90, 143, 286, 465, 264])
    }()
    private static let firstLeg = Totals(tools: [94, 0, 0, 0], tokens: 368_000, completed: 4)
    private static let secondLeg = Totals(tools: [122, 111, 0, 0], tokens: 912_000, completed: 8)
    private static let hour = 3600
    private static let departure = 16 * hour + 20 * 60
    private static let transfer = 17 * hour
    private static let arrival = transfer + 2 * 60 + 18

    static func hours(through second: Int) -> [Totals] {
        var bins = [Totals](repeating: Totals(), count: 24)
        func portion(_ amount: Totals, from start: Int, to end: Int) -> Totals {
            amount.piece(max(0, min(second, end) - start), end - start)
        }
        for i in opening.indices {
            bins[i] = portion(opening[i], from: i * hour, to: min((i + 1) * hour, departure))
        }
        bins[departure / hour].add(portion(firstLeg, from: departure, to: transfer))
        bins[transfer / hour].add(portion(secondLeg, from: transfer, to: arrival))

        // After the trip, simulate two cents every 30 seconds. Close each hour
        // independently, including the partial hour after arrival.
        for i in (arrival / hour)..<bins.count where i * hour < second {
            let elapsed = min(second, (i + 1) * hour) - max(arrival, i * hour)
            let ticks = max(0, elapsed / 30)
            bins[i].add(
                Totals(
                    tools: allocate(ticks * 2, [5, 3, 2, 1]), tokens: Int64(ticks * 9400),
                    completed: ticks / 32))
        }
        return bins
    }
}

private struct LedgerDay {
    var date: Date
    var cal: Calendar
    var y: Int
    var m: Int
    var d: Int

    init(_ day: Date, _ c: Calendar) {
        cal = c
        date = c.startOfDay(for: day)
        y = c.component(.year, from: day)
        m = c.component(.month, from: day)
        d = c.component(.day, from: day)
    }
    private var isReplayMonth: Bool { y == DemoSchedule.year && m == DemoSchedule.month }
    private var isReplayDay: Bool { isReplayMonth && d == DemoSchedule.day }

    var daily: Totals {
        if isReplayMonth && d < DemoSchedule.day { return DemoSchedule.history[d - 1] }
        if isReplayDay { return DemoSchedule.hours(through: 24 * 3600).reduce(into: Totals()) { $0.add($1) } }
        let cents: Int
        if y == DemoSchedule.year, let prior = DemoSchedule.priorMonthlyCents[m] {
            let days = cal.range(of: .day, in: .month, for: date)!.count
            cents = allocate(prior, Array(dayWeights.prefix(days)))[d - 1]
        } else {
            // Stable daily spend in $5.60...$23.89, independent of the process hash seed.
            cents = 560 + ((y * 373 + m * 113 + d * 1637) % 1830)
        }
        return Totals(
            tools: allocate(cents, [57, 24, 13, 6]), extra: cents / 22, tokens: Int64(cents * 4232),
            completed: cents / 73)
    }

    func read(_ at: Date) -> [Totals] {
        let hours = cal.component(.hour, from: at)
        let seconds = cal.component(.minute, from: at) * 60 + cal.component(.second, from: at)
        if isReplayDay { return DemoSchedule.hours(through: hours * 3600 + seconds) }
        var bins = [Totals](repeating: Totals(), count: 24)
        let total = daily
        let allocated = distribute(total, allocate(total.cents, hourlyWeights))
        for i in 0...hours { bins[i] = i < hours ? allocated[i] : allocated[i].piece(seconds, 3600) }
        return bins
    }

    func through(_ at: Date) -> Totals {
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: date), tomorrow <= at { return daily }
        return read(at).reduce(into: Totals()) { $0.add($1) }
    }
}

package struct MockProvider: UsageProvider {
    package let id = "mock"
    package let capabilities = Set(Field.allCases)
    package var scenario: Scenario
    package var threshold: Int?
    package var tz: TimeZone

    package init(_ scenario: Scenario = .standard, _ threshold: Int? = nil, _ tz: TimeZone = zone) {
        self.scenario = scenario
        self.threshold = threshold
        self.tz = tz
    }

    package func snapshot(_ q: Query) async throws -> UsageSnapshot { try read(q) }

    package func read(_ q: Query) throws -> UsageSnapshot {
        guard q.scope.providerID == id else { throw UsageError.identity }
        guard !scenario.fault else { throw UsageError.unavailable }
        let c = calendar(tz)
        let at = q.at
        let today = LedgerDay(at, c)
        let window = c.dateInterval(of: .month, for: at)!
        let hour = c.component(.hour, from: at)
        var bins: [Totals]
        if let threshold {
            bins = [Totals](repeating: Totals(), count: 24)
            bins[hour] = try .threshold(threshold)
        } else {
            bins = today.read(at)
        }
        let day = bins.reduce(into: Totals()) { $0.add($1) }
        var month = day
        var days = [Bucket]()
        for i in 1...c.range(of: .day, in: .month, for: at)!.count {
            if i > today.d {
                days.append(.future)
            } else if i == today.d {
                days.append(.amount(usd(day.cents)))
            } else {
                let date = c.date(byAdding: .day, value: i - 1, to: window.start)!
                let d = threshold == nil ? LedgerDay(date, c).through(at) : Totals()
                month.add(d)
                days.append(.amount(usd(d.cents)))
            }
        }
        var s = UsageSnapshot(
            scope: q.scope, at: at, fetchedAt: at,
            revision: "\(month.cents).\(day.tokens).\(day.completed).\(scenario.rawValue)",
            zoneID: tz.identifier)
        let has = q.fields.contains
        s.freshness = Dictionary(uniqueKeysWithValues: q.fields.map { ($0, at) })
        s.complete = q.fields == capabilities
        if has(.today) {
            s.day = usd(day.cents)
            s.extraDay = usd(day.extra)
        }
        if has(.month) {
            s.month = usd(month.cents)
            s.extraMonth = usd(month.extra)
        }
        if has(.activity) {
            s.tokens = day.tokens
            s.completed = day.completed
        }
        if has(.addOns) { s.extraLeft = max(0, 50 - usd(month.extra)) }
        if has(.plans), scenario != .noQuota {
            s.windows = [
                UsageWindow(
                    id: "monthly", kind: .billingMonth, start: window.start, end: window.end,
                    resetsAt: window.end, used: Measure(usd(month.cents - month.extra)), limit: Measure(500))
            ]
        }
        if has(.tools) {
            s.tools = names.indices.map { Tool(names[$0], usd(day.tools[$0]), usd(month.tools[$0])) }
        }
        if has(.hours) {
            s.hours = bins.enumerated().map { $0.offset > hour ? .future : .amount(usd($0.element.cents)) }
        }
        if has(.days) { s.days = days }
        if has(.months) {
            for i in -5..<0 {
                let start = c.date(byAdding: .month, value: i, to: window.start)!
                var value = 0
                if threshold == nil {
                    for n in 0..<c.range(of: .day, in: .month, for: start)!.count {
                        let date = c.date(byAdding: .day, value: n, to: start)!
                        value += LedgerDay(date, c).through(at).cents
                    }
                }
                s.months.append(.amount(usd(value)))
            }
            s.months.append(.amount(usd(month.cents)))
        }
        return s
    }

    package func counters(scope: Scope, from: Date, through: Date, fields: Set<Field>) async throws
        -> CounterSample
    {
        try sample(scope, from, through, fields)
    }

    package func sample(_ scope: Scope, _ from: Date, _ at: Date, _ fields: Set<Field> = Set(Field.allCases))
        throws -> CounterSample
    {
        let c = calendar(tz)
        guard scope.providerID == id else { throw UsageError.identity }
        guard !scenario.fault else { throw UsageError.unavailable }
        guard from <= at else { throw UsageError.invalid }
        var date = c.startOfDay(for: from)
        var total = Totals()
        if let threshold {
            total = try .threshold(threshold)
        } else {
            while date <= at {
                try Task.checkCancellation()
                let day = LedgerDay(date, c)
                total.add(day.through(at))
                if date < from { try total.subtract(day.through(from)) }
                guard let next = c.date(byAdding: .day, value: 1, to: date), next > date else {
                    throw UsageError.invalid
                }
                date = next
            }
        }
        let tools =
            fields.contains(.tools) ? names.indices.map { Tool(names[$0], usd(total.tools[$0]), nil) } : nil
        let stats = fields.contains(.activity)
        return CounterSample(
            scope: scope, from: from, at: at, total: usd(total.cents), tools: tools,
            period: "from:" + tz.identifier, tokens: stats ? total.tokens : nil,
            completed: stats ? total.completed : nil)
    }
}
