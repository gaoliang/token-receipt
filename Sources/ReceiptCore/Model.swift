import Foundation

package let zone = TimeZone(identifier: "Asia/Shanghai")!
package let golden = ISO8601DateFormatter().date(from: "2026-12-22T17:02:18+08:00")!
package let boarding = golden.addingTimeInterval(-2538)

package func calendar(_ tz: TimeZone = zone) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = tz
    return c
}

package func dateText(_ date: Date, _ format: String, _ tz: TimeZone = zone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = tz
    f.dateFormat = format
    return f.string(from: date)
}

package func double(_ x: Decimal) -> Double { NSDecimalNumber(decimal: x).doubleValue }

package func money(_ amount: Decimal?, _ usd: Bool = true, compact: Bool = false) -> String {
    guard var n = amount, n.isFinite, n >= 0 else { return "—" }
    let pre = usd ? "$" : ""
    if n > 0 && n < 0.01 { return "<" + pre + "0.01" }
    if compact && n > 10000 {
        return pre
            + String(format: n >= 999950 ? "%.1fM" : "%.1fK", double(n) / (n >= 999950 ? 1_000_000 : 1000))
    }
    var v = Decimal()
    NSDecimalRound(&v, &n, 2, .plain)
    let s = NSDecimalNumber(decimal: v).stringValue.split(separator: ".")
    return pre + s[0] + "." + (s.count > 1 ? (String(s[1]) + "0").prefix(2).description : "00")
}

package func percent(_ x: Decimal?) -> String { x.map { String(format: "%.1f%%", double($0) * 100) } ?? "—" }

package func countText(_ x: Int64?) -> String {
    guard let x else { return "—" }
    var n = Double(x)
    var i = 0
    while n >= 999.995 && i < 4 {
        n /= 1000
        i += 1
    }
    return String(format: "%.2f", n).replacingOccurrences(
        of: "\\.?0+$", with: "", options: .regularExpression) + ["", "K", "M", "B", "T"][i]
}

package func elapsed(_ d: TimeInterval) -> String {
    let n = Int(max(0, d))
    return (n >= 3600 ? String(format: "%02d:", n / 3600) : "")
        + String(format: "%02d:%02d", n / 60 % 60, n % 60)
}

package func sanitized(_ s: String, limit: Int = 16) -> String {
    let clean = s.components(separatedBy: .controlCharacters).joined(separator: " ").split(whereSeparator: {
        $0.isWhitespace
    }).joined(separator: " ")
    return clean.count > limit ? String(clean.prefix(limit)) + "…" : clean
}

package enum UnitOfUse: Hashable, Codable, Sendable {
    case money(String)
    case tokens, requests, sessions, messages, percent, credits, units
}

package struct Measure: Equatable, Codable, Sendable {
    package var amount: Decimal
    package var unit: UnitOfUse

    package init(_ a: Decimal, _ u: UnitOfUse = .money("USD")) {
        amount = a
        unit = u
    }
}

package enum WindowKind: String, Codable, Sendable {
    case calendarDay, billingMonth, fixed, rolling, lifetime
}

package struct UsageWindow: Codable, Equatable, Sendable {
    package var id: String
    package var kind: WindowKind
    package var start: Date?
    package var end: Date?
    package var resetsAt: Date?
    package var used: Measure?
    package var limit: Measure?
    package var remaining: Measure? = nil
    package var fractionUsed: Decimal? = nil
    package var estimated = false
    package var descriptor: WindowDescriptor?
    /// Explicitly reported as inactive, distinct from an omitted reset date.
    package var awaitingFirstUse: Bool?

    package func valid(_ at: Date) -> Bool {
        (start ?? .distantPast) <= at && at < (end ?? .distantFuture) && at < (resetsAt ?? .distantFuture)
    }
    package var fraction: Decimal? {
        if let x = fractionUsed, x.isFinite, x >= 0 { return x }
        guard let u = used, let l = limit, u.unit == l.unit, l.amount > 0, u.amount >= 0, l.amount.isFinite,
            u.amount.isFinite
        else { return nil }
        return u.amount / l.amount
    }
    package var usdLeft: Decimal? {
        if let r = remaining, r.unit == .money("USD"), r.amount.isFinite { return max(0, r.amount) }
        guard let u = used, let l = limit, u.unit == l.unit, l.unit == .money("USD"), l.amount > 0,
            u.amount >= 0
        else { return nil }
        return max(0, l.amount - u.amount)
    }
}

package struct Scope: Hashable, Codable, Sendable {
    package var providerID = "mock"
    package var localAccountKey = "standard"
    package var subscriptionID = "demo"
    package var key: String {
        [providerID, localAccountKey, subscriptionID].map { "\($0.utf8.count)-\($0)" }.joined()
    }

    package init(_ account: String = "standard") { localAccountKey = account }
}

package enum Field: String, Hashable, Codable, CaseIterable, Sendable {
    case today, month, plans, addOns, tools, activity, hours, days, months
}

package struct Query: Hashable, Sendable {
    package let scope: Scope
    package let at: Date
    package let fields: Set<Field>

    package init(_ scope: Scope, _ at: Date, _ fields: Set<Field> = Set(Field.allCases)) {
        self.scope = scope
        self.at = at
        self.fields = fields
    }
}

package enum UsageError: Error { case unavailable, identity, invalid }

package protocol UsageProvider: Sendable {
    var id: String { get }
    var capabilities: Set<Field> { get }

    func snapshot(_ query: Query) async throws -> UsageSnapshot

    func counters(scope: Scope, from: Date, through: Date, fields: Set<Field>) async throws -> CounterSample
}

package struct Tool: Codable, Sendable, Equatable {
    package var id: String
    package var name: String
    package var day: Decimal?
    package var month: Decimal?

    package init(_ name: String, _ day: Decimal?, _ month: Decimal?, id: String? = nil) {
        self.id = id ?? name
        self.name = name
        self.day = day
        self.month = month
    }
    package var symbol: String? {
        [
            "Pixel Owl": "eyes", "Code Finch": "bird.fill", "Ink Fox": "pawprint.fill",
            "Note Bee": "leaf.fill",
        ][id]
    }
}

package enum Bucket: Codable, Sendable, Equatable {
    case amount(Decimal)
    case future
    case missing(String)
    case before, unsupported
    package var value: Decimal? {
        if case .amount(let x) = self { return x }
        return nil
    }
    package var summary: String {
        switch self {
        case .amount(let x): return money(x)
        case .future: return L10n.text("尚未到达", "In the future")
        case .missing(let s): return s
        case .before: return L10n.text("尚未开通", "Before activation")
        case .unsupported: return L10n.text("暂不支持", "Unavailable")
        }
    }
}

package struct UsageSnapshot: Sendable, Codable, Equatable {
    package var scope: Scope
    package var at: Date
    package var fetchedAt: Date
    package var revision: String
    package var zoneID = "Asia/Shanghai"
    package var plan = "Demo Plan"
    package var mock = true
    package var origin: PlanOrigin?
    package var restricted: Bool?
    package var reportedAt: Date?
    package var freshness: [Field: Date] = [:]
    package var complete = true
    package var day: Decimal?
    package var month: Decimal?
    package var extraDay: Decimal?
    package var extraMonth: Decimal?
    package var extraLeft: Decimal?
    package var windows: [UsageWindow] = []
    package var accountActivity: AccountActivity?
    package var tools: [Tool]?
    package var hours: [Bucket] = []
    package var days: [Bucket] = []
    package var months: [Bucket] = []
    package var tokens: Int64?
    package var completed: Int?
    package var tz: TimeZone { TimeZone(identifier: zoneID) ?? zone }
    package var period: UsageWindow? { windows.first { $0.kind == .billingMonth && $0.valid(at) } }
    package var quota: Decimal? {
        guard let l = period?.limit, l.unit == .money("USD"), l.amount > 0 else { return nil }
        return l.amount
    }
    package var availablePlan: Decimal? { windows.filter { $0.valid(at) }.compactMap { $0.usdLeft }.min() }
    package var balance: Decimal? {
        guard let a = availablePlan, let e = extraLeft else { return nil }
        return a + e
    }
    /// Only compare quotas in the same unit. A provider can expose a short
    /// rolling limit and a billing-month limit at the same time.
    package var messageQuota: (remaining: Decimal, limit: Decimal?, reset: Date?)? {
        windows.filter { $0.valid(at) }.compactMap { window -> (Decimal, Decimal?, Date?)? in
            let cap = window.limit?.unit == .messages ? window.limit?.amount : nil
            let remaining: Decimal
            if let value = window.remaining, value.unit == .messages {
                remaining = value.amount
            } else if let cap, let used = window.used, used.unit == .messages, used.amount >= 0 {
                remaining = max(0, cap - used.amount)
            } else {
                return nil
            }
            guard remaining.isFinite, remaining >= 0 else { return nil }
            return (remaining, cap, window.resetsAt)
        }.min { $0.0 < $1.0 }
    }
    package var nonMonetarySummary: String? {
        guard day == nil, month == nil, quota == nil, availablePlan == nil else { return nil }
        if let value = messageQuota {
            let limit = value.limit.map { " / " + String(describing: $0) } ?? ""
            let reset =
                value.reset.map { " · " + dateText($0, "HH:mm", tz) + L10n.text(" 重置", " reset") } ?? ""
            return L10n.text("剩 ", "") + String(describing: value.remaining) + limit
                + L10n.text(" 条", " messages left") + reset
        }
        if let usage { return L10n.text("已用 ", "Used ") + percent(usage) }
        return nil
    }
    package var usage: Decimal? { period?.fraction }
    package var time: Decimal? {
        guard let w = period, let a = w.start, let b = w.end, b > a else { return nil }
        return Decimal(at.timeIntervalSince(a)) / Decimal(b.timeIntervalSince(a))
    }
    package var comparison: String {
        guard let t = time, let u = usage else { return L10n.text("进度暂不可比", "No comparison available") }
        let delta = double((u - t) * 100)
        return abs(delta) < 0.05
            ? L10n.text("消耗与时间同步", "Usage is on pace")
            : L10n.text(
                String(format: "消耗%@ %.1f 个百分点", delta > 0 ? "快" : "慢", abs(delta)),
                String(format: "%.1f pp %@", abs(delta), delta > 0 ? "ahead" : "behind"))
    }
    package var rows: [Tool] {
        (tools ?? []).filter { ($0.month ?? 0) > 0 }.sorted {
            $0.month == $1.month ? $0.name < $1.name : $0.month! > $1.month!
        }
    }

    package func valid(_ key: Scope, _ now: Date) -> Bool {
        if origin == .file { return scope == key }
        // Only daily statements expire at local midnight. A live allowance
        // can span several days and has its own reset boundary.
        return scope == key && now >= at && (origin == .live || calendar(tz).isDate(at, inSameDayAs: now))
            && windows.filter { $0.valid(at) }.allSatisfy { $0.valid(now) }
    }
    package static var example: Self { try! MockProvider().read(Query(Scope(), golden)) }
}

package func allocate(_ total: Int, _ weights: [Int]) -> [Int] {
    let sum = weights.reduce(0, +)
    var past = 0
    var acc = 0
    return weights.map { w in
        acc += w
        let next = total * acc / max(sum, 1)
        defer { past = next }
        return next - past
    }
}

package struct CounterSample: Codable, Sendable {
    package var scope: Scope
    package var from: Date
    package var at: Date
    package var total: Decimal?
    package var tools: [Tool]?
    package var period: String
    package var tokens: Int64?
    package var completed: Int?
    package var reason: String?

    package init(
        scope: Scope = Scope(), from: Date, at: Date, total: Decimal?, tools: [Tool]? = nil,
        period: String = "", tokens: Int64? = nil, completed: Int? = nil, reason: String? = nil
    ) {
        self.scope = scope
        self.from = from
        self.at = at
        self.total = total
        self.tools = tools
        self.period = period
        self.tokens = tokens
        self.completed = completed
        self.reason = reason
    }
}

package struct Trip: Sendable, Codable {
    package var name: String
    package var start: Date
    package var end: Date
    package var total: Decimal?
    package var tools: [Tool]?
    package var tokens: Int64?
    package var completed: Int?
    package var reason: String?
    package var countReason: String?
    package var planChanges: [PlanChange]?
    package var zoneID = "Asia/Shanghai"
    package var tz: TimeZone { TimeZone(identifier: zoneID) ?? zone }

    package init(
        name: String, start: Date, end: Date, total: Decimal?, tools: [Tool]? = nil, tokens: Int64? = nil,
        completed: Int? = nil, reason: String? = nil, countReason: String? = nil
    ) {
        self.name = name
        self.start = start
        self.end = end
        self.total = total
        self.tools = tools
        self.tokens = tokens
        self.completed = completed
        self.reason = reason
        self.countReason = countReason
    }
    package static var example: Trip {
        let m = MockProvider()
        var ride = Ride(Scope(), boarding, Set(Field.allCases))
        ride.name = "搜索改版"
        ride.origin = try! m.sample(ride.scope, ride.from, boarding)
        return ride.settle(try! m.sample(ride.scope, ride.from, golden), golden)
    }
}

package enum Item: String, Codable, CaseIterable, Sendable {
    case tools
    case day
    case month
    case extra
    case balance
    case activity
    case progress
    case hours
    case days
    case months
    case footer
    package static let all = Set(allCases)
    package static let normal = all.subtracting([.months])

    package var chineseTitle: String {
        switch self {
        case .tools: return "工具明细"
        case .day: return "今日合计"
        case .month: return "本月累计"
        case .extra: return "加量包明细"
        case .balance: return "剩余额度与重置时间"
        case .activity: return "今日统计 · Token 与会话完成次数"
        case .progress: return "时间与消耗进度对比"
        case .hours: return "今天 · 逐小时柱状图"
        case .days: return "本月 · 逐天柱状图"
        case .months: return "近 6 个月 · 每月柱状图"
        case .footer: return "票尾彩蛋与印章"
        }
    }
}

package struct Mark: Codable, Equatable, Sendable {
    package var id: String
    package var stamp: String
    package var code: String
    package var line: String
    package var reason: String

    package init(_ stamp: String, _ code: String, _ line: String, _ reason: String = "通用彩蛋，随机抽取") {
        id = code
        self.stamp = stamp
        self.code = code
        self.line = line
        self.reason = reason
    }
    package static let golden = Mark("已出单", "TR 03", "凭此小票，可再问一句")
}

package struct Layout {
    package var table = 0.0
    package var mid = 0.0
    package var graphs = 0.0
    package var foot = 0.0
    package var height = 0.0
    package var rows = [Item: Double]()
    package var detail = 0.0

    package init(_ s: UsageSnapshot, _ o: Set<Item>) {
        if s.origin != nil {
            table = 188
            detail = 76
            foot = table + detail * Double(s.windows.count)
            height = foot + (o.contains(.footer) ? 106 : 42)
            return
        }
        let hasCurrency = s.nonMonetarySummary == nil
        let a = o.contains(.day) && hasCurrency
        let b = o.contains(.month) && hasCurrency
        let c = o.contains(.balance)
        table = 115 + (o.contains(.tools) && hasCurrency ? 38 + 21 * Double(max(1, s.rows.count)) : 0)
        var y = table
        if a {
            y += 24
            rows[.day] = y
        }
        if b {
            y += a ? 28 : 24
            rows[.month] = y
        }
        if o.contains(.extra) && ((a && s.extraDay != 0) || (b && s.extraMonth != 0)) {
            y += 26
            rows[.extra] = y
        }
        if c {
            y += a || b ? 22 : 24
            rows[.balance] = y
            if hasCurrency && (s.extraLeft != 0 || s.availablePlan == nil) {
                y += 26
                detail = y
            }
        }
        if a || b || c { y += 16 }
        if o.contains(.activity) && (s.tokens != nil || s.completed != nil) {
            rows[.activity] = y + (a || b || c ? 9 : 12)
            y += 24
        }
        mid = y
        y += o.contains(.progress) ? 77 : (c ? 32 : 0)
        graphs = y
        for (i, h) in [(Item.hours, 76.0), (.days, 84), (.months, 75)] where o.contains(i) {
            rows[i] = y
            y += h
        }
        foot = y
        height = y + (o.contains(.footer) ? 120 : 44)
    }

    package init(_ t: Trip, _ o: Set<Item>) {
        if let changes = t.planChanges {
            table = t.tokens == nil ? 118 : 141
            detail = Double(changes.count) * 50
            foot = table + detail
            height = foot + (o.contains(.footer) ? 116 : 44)
            return
        }
        table = o.contains(.activity) ? 141 : 118
        detail = o.contains(.tools) && (t.total ?? 0) > 0 ? 12 + 20 * Double(max(1, t.tools?.count ?? 0)) : 0
        mid = table + 23 + detail
        foot = mid + ((t.reason != nil || (o.contains(.activity) && t.countReason != nil)) ? 40 : 22)
        height = foot + (o.contains(.footer) ? 116 : 44)
    }

    package init(height: Double) { self.height = height }
}
