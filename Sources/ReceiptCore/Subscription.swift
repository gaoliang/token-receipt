import Foundation

package enum PlanID: String, Codable, Sendable, CaseIterable {
    case codex, antigravity, vercel

    package var title: String {
        switch self {
        // The stable source ID names the client used to read this subscription.
        // Codex is also an independent source of local session statistics.
        case .codex: return "ChatGPT"
        case .antigravity: return "Antigravity"
        case .vercel: return "Vercel Token Pass"
        }
    }
}

package enum PlanOrigin: String, Codable, Sendable {
    case live, sample, file

    package var title: String {
        switch self {
        case .live: return L10n.text("订阅额度", "Plan limits")
        case .sample: return L10n.text("演示数据", "Demo data")
        case .file: return L10n.text("导入快照", "Imported snapshot")
        }
    }
}

/// Keep provider terminology separate from UI strings and from monetary usage.
package enum WindowDescriptor: Equatable, Codable, Sendable {
    case interval(minutes: Int?, group: String?)
    case monthly, individual, credits

    package var title: String {
        switch self {
        case .interval(let minutes, let group):
            let interval: String
            switch minutes {
            case 10080: interval = L10n.text("每周", "Weekly")
            case 1440: interval = L10n.text("每日", "Daily")
            case let n? where n.isMultiple(of: 60): interval = L10n.text("\(n/60) 小时", "\(n/60)h")
            case let n?: interval = L10n.text("\(n) 分钟", "\(n) min")
            case nil: interval = L10n.text("使用额度", "Allowance")
            }
            return [group, interval].compactMap { $0 }.joined(separator: " · ")
        case .monthly: return L10n.text("月度额度", "Monthly allowance")
        case .individual: return L10n.text("个人额度", "Individual limit")
        case .credits: return L10n.text("可用点数", "Credits")
        }
    }
}

extension UsageWindow {
    package var title: String { descriptor?.title ?? L10n.text("额度", "Allowance") }

    package var left: String {
        if let usdLeft { return money(usdLeft, compact: true) }
        if let r = remaining, r.unit == .credits { return "\(r.amount) " + L10n.text("点", "cr") }
        if let fraction { return percent(max(0, 1 - fraction)) }
        if let r = remaining, r.unit == .units { return String(describing: r.amount) }
        return "—"
    }

    package func resetLabel(in tz: TimeZone) -> String {
        if awaitingFirstUse == true { return L10n.text("首次使用后开始计时", "Starts on first use") }
        guard let resetsAt else { return L10n.text("重置时间未知", "No reset reported") }
        return L10n.text("重置 ", "Resets ") + dateText(resetsAt, "MM/dd HH:mm", tz)
    }

    package func compactResetLabel(in tz: TimeZone, now: Date = Date()) -> String {
        if awaitingFirstUse == true { return L10n.text("首次使用后计时", "Starts on 1st use") }
        guard let resetsAt else {
            return fraction == 0
                ? L10n.text("未使用", "Unused")
                : L10n.text("重置未知", "No reset")
        }
        let delta = resetsAt.timeIntervalSince(now)
        if delta <= 0 { return L10n.text("即将重置", "Resetting") }
        if delta < 3600 {
            let minutes = max(1, Int(delta / 60))
            return L10n.text("\(minutes)m 后重置", "\(minutes)m left")
        }
        if delta < 86400 {
            let hours = Int(delta / 3600)
            let minutes = Int(delta.truncatingRemainder(dividingBy: 3600) / 60)
            let span = minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
            return L10n.text("\(span) 后", "\(span) left")
        }
        let days = Int(delta / 86400)
        let hours = Int((delta - Double(days) * 86400) / 3600)
        return L10n.text("\(days)d \(hours)h 后重置", "Resets \(days)d \(hours)h")
    }
}

extension UsageSnapshot {
    /// Compare normalized depletion only. A balance with no denominator cannot
    /// outrank a known percentage just because its number is smaller.
    package var focus: UsageWindow? {
        if scope.providerID == PlanID.vercel.rawValue {
            // Both Vercel allowances constrain the same purchase. The pass
            // stops as soon as either USD balance is exhausted.
            return windows.filter { $0.usdLeft != nil }.min {
                ($0.usdLeft ?? 0) < ($1.usdLeft ?? 0)
            } ?? windows.first
        }
        let comparable = windows.filter { $0.fraction != nil }
        return comparable.max { ($0.fraction ?? 0) < ($1.fraction ?? 0) }
            ?? windows.first { $0.remaining != nil } ?? windows.first
    }
    package var planStatus: String {
        if origin == .file { return L10n.text("快照", "Snapshot") }
        if restricted == true { return L10n.text("已受限", "Restricted") }
        guard let focus else { return "—" }
        let qualifier =
            scope.providerID == PlanID.vercel.rawValue
            ? focus.title + " " : (focus.modelGroup?.shortName).map { $0 + " " } ?? ""
        return qualifier + L10n.text("剩 ", "") + focus.left + L10n.text("", " left")
    }
}

package enum PlanError: Error, Equatable {
    case missingTool, unavailable, invalid, timedOut, noPass, authentication, expired
    package var message: String {
        switch self {
        case .missingTool: return L10n.text("未检测到客户端，请检查小票设置", "Client not found. Check Receipt Settings.")
        case .unavailable: return L10n.text("暂时无法读取额度，请检查连接", "Cannot read limits. Check your connection.")
        case .invalid: return L10n.text("未识别到有效额度数据", "No recognizable quota data")
        case .timedOut: return L10n.text("读取超时，请稍后再试", "Request timed out. Try again later.")
        case .noPass: return L10n.text("此团队没有启用 Token Pass", "No active Token Pass for this team")
        case .authentication: return L10n.text("请检查登录状态或密钥", "Check your sign-in or API key")
        case .expired: return L10n.text("额度窗口已过期，请刷新", "Limit expired. Refresh to check again.")
        }
    }
}

/// Transport is supplied by the host. The ledger never needs a credential or
/// the user's profile. A new source has a fresh identity even for the same CLI.
package struct PlanProvider: UsageProvider {
    package let plan: PlanID
    package let origin: PlanOrigin
    package let scope: Scope
    package var id: String { plan.rawValue }
    package let capabilities: Set<Field> = [.plans]
    private let read: @Sendable (Query) async throws -> UsageSnapshot
    package static let byteLimit = 1_048_576

    private static func scope(for plan: PlanID, origin: PlanOrigin) -> Scope {
        var scope = Scope(UUID().uuidString)
        scope.providerID = plan.rawValue
        scope.subscriptionID = origin.rawValue
        return scope
    }

    package init(
        _ plan: PlanID, origin: PlanOrigin = .live,
        load: @escaping @Sendable (Date) async throws -> Data
    ) {
        self.init(plan, origin: origin, report: { date in (try await load(date), nil) })
    }

    package init(
        _ plan: PlanID, origin: PlanOrigin,
        report: @escaping @Sendable (Date) async throws -> (limits: Data, activity: Data?)
    ) {
        self.plan = plan
        self.origin = origin
        scope = Self.scope(for: plan, origin: origin)
        read = { query in
            let result = try await report(query.at)
            var snapshot = try Self.decode(result.limits, plan: plan, origin: origin, query: query)
            if plan == .codex, let reply = result.activity {
                snapshot.accountActivity = AccountActivity(codexReply: reply)
            }
            return snapshot
        }
    }

    /// Keep the normalized windows only. The input can contain unrelated
    /// accounts, email addresses and other providers' usage.
    package init(importing plan: PlanID, data: Data, at date: Date = Date()) throws {
        self.plan = plan
        origin = .file
        scope = Self.scope(for: plan, origin: .file)
        let imported = try Self.decode(data, plan: plan, origin: .file, query: Query(scope, date))
        read = { query in
            var result = imported
            result.at = query.at
            return result
        }
    }

    package func snapshot(_ query: Query) async throws -> UsageSnapshot {
        guard query.scope == scope else { throw UsageError.identity }
        return try await read(query)
    }

    private static func decode(_ data: Data, plan: PlanID, origin: PlanOrigin, query: Query) throws
        -> UsageSnapshot
    {
        guard data.count <= Self.byteLimit else { throw PlanError.invalid }
        var value = UsageSnapshot(
            scope: query.scope, at: query.at, fetchedAt: query.at,
            revision: String(query.at.timeIntervalSince1970), zoneID: TimeZone.current.identifier,
            plan: plan.title,
            mock: origin == .sample, origin: origin, freshness: [.plans: query.at])
        do {
            try value.decodeWindows(data, for: plan)
        } catch let error as PlanError { throw error } catch { throw PlanError.invalid }
        guard !value.windows.isEmpty, value.windows.count <= 8,
            Set(value.windows.map(\.id)).count == value.windows.count
        else { throw PlanError.invalid }
        if origin != .file {
            if plan == .antigravity { value.windows.removeAll { !$0.valid(query.at) } }
            guard !value.windows.isEmpty, value.windows.allSatisfy({ $0.valid(query.at) }) else {
                throw PlanError.expired
            }
        }
        return value
    }

    package func counters(scope: Scope, from: Date, through: Date, fields: Set<Field>) async throws
        -> CounterSample
    {
        throw UsageError.unavailable
    }
}
