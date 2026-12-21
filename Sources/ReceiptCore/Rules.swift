import Foundation

extension Mark {
    package static let sample = Mark("样票", "DEMO", "本单由想象力买单", "固定样票")
    package static let stub = Mark("存根", "COPY", "信号走丢了，小票还在", "离线缓存")
    package static let general: [Mark] = {
        let phrases = [
            "回车一敲，小票一条", "AI 一动脑，刀乐就变少", "凭此小票，可再问一句", "小票留好，上下文会忘", "这单算谁的？算力的", "打印小票也算输出吗？",
            "您点的「小改一下」已出锅", "说好只改一行的呢？", "打包，谢谢。顺便部署一下",
        ]
        return phrases.enumerated().map { Mark("已出单", "TR 0\($0.offset+1)", $0.element) } + [
            Mark("加纸", "ROLL", "多问一句，加纸一卷"), Mark("大力", "POWER", "大力出奇迹，大模型出小票"),
            Mark("已拉齐", "SYNC", "需求已拉齐，额度已拉满"), Mark("另计", "THINK", "回复只写了个「好」，思考另计"),
            Mark("不退换", "FINAL", "Token 一经售出，概不回滚"), Mark("有产出", "OUTPUT", "今日新增100篇《AI 提效最佳实践》"),
        ]
    }()

    // Codes are stable across languages and already stored with each printed receipt.
    // Keep the original mark for matching, deduplication, and saved paper.
    package var localized: Mark {
        guard L10n.isEnglish, let text = Self.english[code] else { return self }
        var mark = self
        mark.stamp = text.stamp
        mark.line = text.line
        if let explanation = text.reason {
            mark.reason = explanation
        } else if reason.hasSuffix(Self.dominantToolSuffix) {
            let name = reason.dropLast(Self.dominantToolSuffix.count)
            mark.reason = "\(name) accounts for over 90% of today's usage"
        } else if reason == Mark.golden.reason {
            mark.reason = "Random receipt message"
        }
        return mark
    }

    private static let dominantToolSuffix = " 占今日用量超过 90%"
    private static let english: [String: (stamp: String, line: String, reason: String?)] = [
        "DEMO": ("DEMO", "Paid for with imagination.", "Sample receipt"),
        "COPY": ("COPY", "No signal. Still got paper.", "Offline copy"),
        "TR 01": ("PAID", "Hit return. Get a receipt.", nil),
        "TR 02": ("PAID", "A penny for its thoughts.", nil),
        "TR 03": ("PAID", "Good for one more prompt.", nil),
        "TR 04": ("PAID", "Keep this. Context expires.", nil),
        "TR 05": ("PAID", "Put it on the GPU's tab.", nil),
        "TR 06": ("PAID", "Does this count as output?", nil),
        "TR 07": ("PAID", "Your tiny edit is ready.", nil),
        "TR 08": ("PAID", "So much for one line.", nil),
        "TR 09": ("PAID", "To go, please. And deploy.", nil),
        "ROLL": ("ROLL", "Another prompt, another roll.", nil),
        "POWER": ("FULL", "Big model. Little receipt.", nil),
        "SYNC": ("SYNC", "In sync. Out of quota.", nil),
        "THINK": ("PLUS", "“OK.” Thinking sold separately.", nil),
        "FINAL": ("SOLD", "All token sales are final.", nil),
        "OUTPUT": ("DONE", "100 new productivity guides.", nil),
        "END": ("OUT", "Sold out. Thanks for stopping by!", "No remaining balance"),
        "LOW": ("LOW", "Last call for prompts.", "5% or less remaining"),
        "ZERO": ("OPEN", "Your first prompt awaits.", "No usage today"),
        "V 50": ("THU", "Thursday special. Spot me $50?", "At least $50 on Thursday"),
        "FAST": ("FAST", "Your quota took a cab.", "Usage is at least 20 percentage points ahead"),
        "100-0": ("$100", "Spend $100. Save $0.", "At least $100 today"),
        "02-05": ("LATE", "Agents work the night shift.", "Between 2 AM and 5 AM"),
        "EOM": ("PACK", "Can I take the rest to go?", "70% or less used at month end"),
        "SLOW": ("SLOW", "Your quota took a stroll.", "Usage is at least 20 percentage points behind"),
        "MINI": ("MINI", "It was just a question!", "Up to $10 today"),
        "5+": ("5+", "The token variety pack.", "At least five tools used today"),
        "OWL": ("OWL", "Night owl on duty.", nil),
        "SOLO": ("SOLO", "The finch flew solo.", nil),
        "INK": ("INK", "The fox ran out of ink.", nil),
        "BUZZ": ("BUZZ", "A full day of token hunting.", nil),
        "VIP": ("VIP", "One tool stole the show.", nil),
    ]

    package static func matching(_ s: UsageSnapshot, _ o: Set<Item>) -> [Mark] {
        let c = calendar(s.tz)
        let day = o.contains(.day) ? s.day : nil
        let d = day ?? -1
        var matches = [Mark]()
        if o.contains(.balance), let b = s.balance {
            if b == 0 {
                matches.append(Mark("售罄", "END", "今日售罄，感谢惠顾", "可用余额为零"))
            } else if let quota = s.quota, b > 0 && b <= quota / 20 {
                matches.append(Mark("余量少", "LOW", "本店即将打烊，请按需点单", "剩余额度不超过 5%"))
            }
        }
        if d == 0 { matches.append(Mark("未开张", "ZERO", "今日首单，虚位以待", "今日用量为零")) }
        if c.component(.weekday, from: s.at) == 5 && d >= 50 {
            matches.append(Mark("周四券", "V 50", "疯狂星期四，V 我 50 刀", "周四用量达到 $50"))
        }
        var delta: Decimal = 0
        if o.contains(.progress), let u = s.usage, let t = s.time { delta = u - t }
        if delta >= 0.2 { matches.append(Mark("倍速", "FAST", "日历还在走，额度打了个车", "消耗快至少 20 个百分点")) }
        if d >= 100 { matches.append(Mark("满百", "100-0", "满 100 减 0，感谢惠顾", "今日用量达到 $100")) }
        if (2..<5).contains(c.component(.hour, from: s.at)), d > 0 {
            matches.append(Mark("夜班", "02-05", "人可以休息，Agent 不打烊", "凌晨两点到五点"))
        }
        if o.contains(.progress), let ratio = s.usage, ratio <= 0.70,
            c.component(.day, from: s.at) == c.range(of: .day, in: .month, for: s.at)?.count
        {
            matches.append(Mark("打包", "EOM", "老板，剩下的能打包吗？", "月末套餐已用不满七成或正好七成"))
        }
        if delta <= -0.2 { matches.append(Mark("慢放", "SLOW", "日历在赶路，额度在逛街", "消耗慢至少 20 个百分点")) }
        if d > 0 && d <= 10 { matches.append(Mark("尝鲜装", "MINI", "我就问问，也要钱啊？", "今日用量不超过 $10")) }
        guard o.contains(.tools), d > 0, let rows = s.tools, rows.allSatisfy({ ($0.day ?? -1) >= 0 }),
            rows.reduce(Decimal(0), { $0 + ($1.day ?? 0) }) == d
        else { return matches }
        if rows.filter({ ($0.day ?? 0) > 0 }).count >= 5 {
            matches.append(Mark("全家桶", "5+", "今日份 Token 全家桶", "至少五个工具有今日用量"))
        }
        if let row = rows.first(where: { ($0.day ?? 0) * 10 > d * 9 }) {
            let name = row.name.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
            let reason = row.name + dominantToolSuffix
            switch name {
            case "pixelowl": matches.append(Mark("夜猫子", "OWL", "猫头鹰值班，鼠标先下班", reason))
            case "codefinch": matches.append(Mark("独奏", "SOLO", "说好合奏，雀儿包场了", reason))
            case "inkfox": matches.append(Mark("加墨", "INK", "狐狸没掉毛，打印机掉墨了", reason))
            case "notebee": matches.append(Mark("采蜜", "BUZZ", "蜜蜂采了一整天 Token", reason))
            case "", "其他", "others", "other", "unknown", "未知", "汇总": break
            default: matches.append(Mark("包场", "VIP", "今天这店，就一个店员在忙", reason))
            }
        }
        return matches
    }
}

package struct MarkBook: Codable {
    var days = [Scope: String]()
    var used = [Scope: Set<String>]()

    package init() {}

    package mutating func take(_ s: UsageSnapshot, _ o: Set<Item>, _ pick: (Int) -> Int) -> Mark {
        guard o.contains(.footer) else { return .golden }
        let day = dateText(s.at, "yyyyMMdd", s.tz)
        if days[s.scope] != day {
            days[s.scope] = day
            used[s.scope] = []
        }
        let matches = Mark.matching(s, o)
        let pool = Mark.general + matches
        let result = matches.first { used[s.scope]?.contains($0.id) != true } ?? pool[pick(pool.count)]
        if matches.contains(result) { used[s.scope, default: []].insert(result.id) }
        return result
    }
}

package struct AlertPlan: Codable, Equatable {
    package var mode: Int
    package var step: Int
    package var hour: Int?

    package init(_ mode: Int, _ step: Int, _ hour: Int? = nil) {
        self.mode = mode
        self.step = step
        self.hour = hour
    }

    package func index(_ s: UsageSnapshot) -> Int? {
        guard step > 0 && step <= (mode == 2 ? 100 : 1_000_000) else { return nil }
        let raw: Decimal
        if mode == 1, let value = s.month {
            raw = value
        } else if mode == 2, let fraction = s.period?.fraction {
            raw = fraction * 100
        } else {
            return nil
        }
        guard raw.isFinite, raw >= 0, raw < Decimal(Int.max) else { return nil }
        var n = raw / Decimal(step)
        var result = Decimal()
        NSDecimalRound(&result, &n, 0, .down)
        return NSDecimalNumber(decimal: result).intValue
    }
}

package struct Alerts: Codable {
    struct Record: Codable { var month: String, high: Int }
    private var latest = [String: Record]()
    private var printed = [Scope: String]()
    private var active = [Scope: String]()

    package init() {}

    /// Polling and printing share a single decision, including the provider's local day.
    package func dailyDue(_ scope: Scope, _ plan: AlertPlan, _ since: Date, _ now: Date, _ tz: TimeZone)
        -> Bool
    {
        guard let hour = plan.hour, (0..<24).contains(hour) else { return false }
        let local = calendar(tz)
        guard let target = local.date(bySettingHour: hour, minute: 0, second: 0, of: now),
            local.isDate(target, inSameDayAs: now), since <= target, target <= now
        else { return false }
        return (printed[scope] ?? "") < dateText(now, "yyyyMMdd", tz)
    }

    package mutating func evaluate(_ s: UsageSnapshot, _ plan: AlertPlan, _ since: Date, commit: Bool)
        -> String?
    {
        let scheduled = s.day != nil && dailyDue(s.scope, plan, since, s.at, s.tz)
        if scheduled && commit { printed[s.scope] = dateText(s.at, "yyyyMMdd", s.tz) }
        // A monthly plan can renew mid-month. Calendar spend still follows the civil month.
        let cycle = plan.mode == 2 ? s.period?.start : nil
        let rollsWithMonth = cycle == calendar(s.tz).dateInterval(of: .month, for: s.at)?.start
        let month = dateText(
            cycle ?? s.at, cycle == nil || rollsWithMonth ? "yyyyMM" : "yyyyMMddHHmmss", s.tz)
        let key = s.scope.key + "/\(plan.mode)/\(plan.step)"
        var threshold: String?
        if plan.mode == 0 { active[s.scope] = nil }
        if let i = plan.index(s) {
            if active[s.scope] != key || latest[key] == nil {
                active[s.scope] = key
                latest[key] = Record(month: month, high: i)
            } else if var value = latest[key], month >= value.month {
                if month > value.month {
                    value = Record(month: month, high: 0)
                    latest[key] = value
                }
                if i > value.high {
                    let crossed = i * plan.step
                    threshold =
                        plan.mode == 1
                        ? L10n.text("本月用量已达 $\(crossed)", "Monthly spend reached $\(crossed)")
                        : L10n.text("本月套餐已达 \(crossed)%", "Monthly plan reached \(crossed)%")
                    if commit {
                        value.high = i
                        latest[key] = value
                    }
                }
            }
        }
        guard scheduled else { return threshold }
        guard let threshold else { return L10n.text("每日定时小票", "Daily receipt") }
        return L10n.text("定时小票", "Scheduled receipt") + " · " + threshold
    }
}

/// The raw values were saved by earlier releases. Only convert them for display.
package enum TripIssue: String {
    case frozen = "来源切换，计费已冻结"
    case missingStart = "仅计时 · 起点账单缺失"
    case missingEnd = "终点用量暂不可用"
    case changedSource = "账单来源或周期已变化"
    case rollback = "时间或账单回退"
    case reset = "跨日后计数已重置"
    case invalidCount = "计数回退或无效"

    package var localized: String {
        switch self {
        case .frozen: return L10n.text(rawValue, "Source changed · Meter frozen")
        case .missingStart: return L10n.text(rawValue, "Timer only · No starting balance")
        case .missingEnd: return L10n.text(rawValue, "Ending usage unavailable")
        case .changedSource: return L10n.text(rawValue, "Source or billing period changed")
        case .rollback: return L10n.text(rawValue, "Time or usage moved backwards")
        case .reset: return L10n.text(rawValue, "Activity counters reset")
        case .invalidCount: return L10n.text(rawValue, "Invalid activity count")
        }
    }
}

extension Trip {
    package var localized: Trip {
        var trip = self
        if let reason, let issue = TripIssue(rawValue: reason) { trip.reason = issue.localized }
        if let countReason, let issue = TripIssue(rawValue: countReason) {
            trip.countReason = issue.localized
        }
        return trip
    }
}

extension CounterSample {
    /// A second read may add detail but must never change the anchor used for billing.
    package func addingDetails(_ detail: CounterSample?) -> CounterSample {
        guard let detail, detail.scope == scope, detail.from == from, detail.at == at,
            detail.total == total, detail.period == period
        else { return self }
        var value = self
        value.tools = detail.tools ?? tools
        value.tokens = detail.tokens.flatMap { $0 >= 0 ? $0 : nil } ?? tokens
        value.completed = detail.completed.flatMap { $0 >= 0 ? $0 : nil } ?? completed
        return value
    }
}

/// All reads of one billing instant share a deadline. Optional line items can never
/// extend the waiting time for a receipt or replace a valid summary with a timeout.
package struct MeterRequest: Sendable {
    private let source: any UsageProvider
    private let ride: Ride
    private let instant: Date
    private let deadline: ContinuousClock.Instant

    package init(
        _ source: any UsageProvider, for ride: Ride, at instant: Date, timeout: Duration = .milliseconds(2500)
    ) {
        self.source = source
        self.ride = ride
        self.instant = instant
        deadline = ContinuousClock().now.advanced(by: timeout)
    }

    package func summary() async -> CounterSample? { await read([.today]) }

    package func detailed(_ summary: CounterSample) async -> CounterSample {
        guard !ride.fields.subtracting([.today]).isEmpty else { return summary }
        return summary.addingDetails(await read(ride.fields))
    }

    package func refresh() async -> CounterSample? { await read(ride.fields) }

    private func read(_ fields: Set<Field>) async -> CounterSample? {
        let clock = ContinuousClock()
        guard !Task.isCancelled, clock.now < deadline, source.id == ride.scope.providerID else { return nil }
        // Closing the stream releases the caller even for a provider that ignores cancellation.
        // A task group would wait for that provider to finish before returning.
        let (stream, response) = AsyncStream<CounterSample>.makeStream()
        let reader = Task {
            defer { response.finish() }
            guard
                let result = try? await source.counters(
                    scope: ride.scope, from: ride.from, through: instant, fields: fields),
                !Task.isCancelled, clock.now < deadline, ride.accepts(result, at: instant)
            else { return }
            response.yield(result)
        }
        let timer = Task {
            try? await clock.sleep(until: deadline, tolerance: nil)
            response.finish()
        }
        defer {
            reader.cancel()
            timer.cancel()
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
    }
}

package struct Ride: Codable, Sendable {
    package var id = UUID()
    package var scope: Scope
    package var start: Date
    package var name = ""
    package var end: Date?
    package var origin: CounterSample?
    package var last: CounterSample?
    package var fields: Set<Field>
    package var zoneID = "Asia/Shanghai"
    package var frozen: String?

    package init(_ scope: Scope, _ start: Date, _ fields: Set<Field>) {
        self.scope = scope
        self.start = start
        self.fields = fields
    }
    package var from: Date { calendar(TimeZone(identifier: zoneID) ?? zone).startOfDay(for: start) }

    package func accepts(_ sample: CounterSample, at cutoff: Date) -> Bool {
        guard sample.scope == scope, sample.from == from, sample.at == cutoff, cutoff >= start else {
            return false
        }
        return sample.total.map { $0.isFinite && $0 >= 0 } ?? true
    }

    package func settle(_ sample: CounterSample?, _ now: Date) -> Trip {
        var t = Trip(name: name, start: start, end: end ?? now, total: nil)
        t.zoneID = zoneID
        if let frozen {
            t.reason = frozen
            return t
        }
        guard let a = origin, a.at == start else {
            t.reason = TripIssue.missingStart.rawValue
            return t
        }
        guard let b = sample, end == nil || b.at == end else {
            t.reason = TripIssue.missingEnd.rawValue
            return t
        }
        guard a.scope == b.scope, a.scope == scope, a.from == from, a.from == b.from else {
            t.reason = TripIssue.changedSource.rawValue
            return t
        }
        guard b.at >= a.at, b.at <= t.end else {
            t.reason = TripIssue.rollback.rawValue
            return t
        }
        // A provider may report activity without a price. Never infer a price from counters.
        let local = calendar(t.tz)
        if a.period == b.period && (!a.period.isEmpty || local.isDate(a.at, inSameDayAs: b.at)) {
            if let l = a.tokens, let h = b.tokens {
                if l >= 0 && h >= l {
                    t.tokens = h - l
                } else {
                    t.countReason = TripIssue.invalidCount.rawValue
                }
            }
            if let l = a.completed, let h = b.completed {
                if l >= 0 && h >= l {
                    t.completed = h - l
                } else {
                    t.countReason = TripIssue.invalidCount.rawValue
                }
            }
        } else if (a.tokens != nil && b.tokens != nil) || (a.completed != nil && b.completed != nil) {
            t.countReason = TripIssue.reset.rawValue
        }
        if let x = a.total, x.isFinite, x >= 0 {
            guard let y = b.total, y.isFinite else {
                t.reason = TripIssue.missingEnd.rawValue
                return t
            }
            guard y >= x else {
                t.reason = TripIssue.rollback.rawValue
                return t
            }
            t.total = y - x
            if let left = a.tools, let right = b.tools { t.tools = Self.difference(left, right, x, y) }
        } else {
            t.reason = TripIssue.missingStart.rawValue
        }
        return t
    }

    static func difference(_ left: [Tool], _ right: [Tool], _ x: Decimal, _ y: Decimal) -> [Tool]? {
        func matches(_ list: [Tool], _ amount: Decimal, _ n: Int) -> Bool {
            // Allow at most one microdollar of rounding per line and ten per statement.
            list.allSatisfy { $0.day?.isFinite == true && ($0.day ?? -1) >= 0 }
                && abs(list.reduce(Decimal(0)) { $0 + ($1.day ?? 0) } - amount) <= Decimal(max(10, n))
                    / 1_000_000
        }
        guard matches(left, x, left.count), matches(right, y, right.count) else { return nil }
        let a = Dictionary(grouping: left, by: \.id)
        let b = Dictionary(grouping: right, by: \.id)
        var rows = [Tool]()
        for id in Set(a.keys).union(b.keys) {
            guard let name = b[id]?.first?.name else { return nil }
            let low = (a[id] ?? []).reduce(Decimal(0)) { $0 + ($1.day ?? 0) }
            let high = (b[id] ?? []).reduce(Decimal(0)) { $0 + ($1.day ?? 0) }
            if high < low { return nil }
            if high > low { rows.append(Tool(name, high - low, nil, id: id)) }
        }
        guard matches(rows, y - x, left.count + right.count) else { return nil }
        return rows.sorted { $0.day == $1.day ? $0.name < $1.name : ($0.day ?? 0) > ($1.day ?? 0) }
    }
}
