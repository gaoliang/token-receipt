import AppKit
import ReceiptCore

/// A composite print never merges balances, activity or the refresh clocks of
/// different accounts. Only this immutable projection goes to the renderer.
struct PlanOverview: Equatable {
    struct Row: Equatable {
        let id: PlanID
        let snapshot: UsageSnapshot?
        let failure: PlanError?
        let fetching: Bool

        var action: String {
            if fetching { return L10n.text("读取中…", "Reading…") }
            switch (id, failure) {
            case (.codex, .authentication):
                return L10n.text("登录 Codex 后点此重试", "Sign in to Codex, then click to retry")
            case (.vercel, .authentication):
                return L10n.text("重新输入网关密钥", "Re-enter Gateway key")
            case (_, .unavailable), (_, .timedOut):
                return L10n.text("暂时无法读取 · 点此重试", "Unavailable · Click to retry")
            case (.antigravity, nil), (.antigravity, .expired):
                return L10n.text("点此手动读取额度", "Click to read limits")
            case (.antigravity, .missingTool):
                return L10n.text("设置官方 agy", "Set up agy")
            case (.antigravity, .authentication):
                return L10n.text("登录 Antigravity", "Sign in to Antigravity")
            default: return failure?.message ?? L10n.text("待读取", "Not refreshed")
            }
        }

        var height: Double { snapshot == nil ? 65 : 103 }
    }
    let rows: [Row]
    var hasReadings: Bool { rows.contains { $0.snapshot != nil } }
    var waitingForFirstReading: Bool { !hasReadings && rows.allSatisfy(\.fetching) }
    var retryTarget: PlanID? {
        guard rows.count == 1, let row = rows.first, row.snapshot == nil, !row.fetching else { return nil }
        return row.id
    }
    var activity: AccountActivity? { rows.first { $0.id == .codex }?.snapshot?.accountActivity }
    var sample: Bool { rows.contains { $0.snapshot?.origin == .sample } }
    var footerY: Double {
        rows.reduce(115.0) { $0 + $1.height } + (activity == nil ? 0 : 113)
    }
    func height(footer: Bool) -> Double { footerY + (footer && hasReadings ? 104 : 40) }
}

extension Pen {
    func overviewReceipt(
        _ overview: PlanOverview, _ options: Set<Item>, _ tips: inout [Tip], _ label: inout String
    ) {
        header(plan: "PLANS", badge: "AI")
        let title =
            overview.sample
            ? L10n.text("演示数据 · 剩余额度", "Demo data · Allowances")
            : L10n.text("订阅与套餐 · 剩余额度", "Plans · Allowances")
        text(title, 24, 99, 12, .bold, .left, 190)
        let newest = overview.rows.compactMap(\.snapshot).map(\.fetchedAt).max()
        if let newest {
            text(dateText(newest, "MM/dd", .current), 278, 99, 12, .medium, .right, 78, ink, true)
        }
        label = title
        var y = 115.0
        for row in overview.rows {
            dash(y)
            if let s = row.snapshot, let focus = s.focus {
                let restricted = s.restricted == true
                let left = restricted ? L10n.text("已受限", "Restricted") : focus.left
                text(s.plan, 24, y + 20, 16, .heavy, .left, 162)
                text(left, 278, y + 20, 19, .bold, .right, 88, ink, true)
                let reset = focus.resetLabel(in: s.tz)
                let window = row.id == .vercel ? L10n.text("团队 · ", "Team · ") + focus.title : focus.title
                text(window, 24, y + 42, 11.5, .semibold, .left, 135)
                text(reset, 278, y + 42, 11, .medium, .right, 114, ink, true)
                if let used = focus.fraction, !restricted {
                    allowanceBar(1 - double(used), y + 55)
                } else {
                    for i in 0..<63 { fill(boxRect(24 + Double(i) * 4, y + 59, 1, 1), ink, 0.4) }
                }
                let secondary = s.windows.first { $0.id != focus.id }
                let note = secondary.map { $0.title + "  " + $0.left } ?? ""
                let state: String
                if row.failure != nil {
                    state = L10n.text("重试 · 上次", "Retry · Last")
                } else if row.fetching {
                    state = L10n.text("刷新中", "Updating")
                } else {
                    state = row.id == .antigravity ? L10n.text("手动", "Manual") : L10n.text("读取", "Read")
                }
                let time = state + " " + dateText(s.reportedAt ?? s.fetchedAt, "MM/dd HH:mm", s.tz)
                text(note, 24, y + 82, 11, .medium, .left, 135)
                text(time, 278, y + 82, 10.5, .medium, .right, 113, row.failure == nil ? ink : 0xa43320, true)
                let summary = [s.plan, left, window, reset, note, time].filter { !$0.isEmpty }.joined(
                    separator: " · ")
                if let failure = row.failure {
                    let retry = [s.plan, failure.message, L10n.text("点此重试", "Click to retry")]
                    tips.append(
                        Tip(
                            box: boxRect(157, y + 66, 126, 32),
                            label: retry.joined(separator: " · "), connect: row.id))
                } else {
                    tips.append(Tip(box: boxRect(24, y, 254, row.height), label: summary))
                }
                label += "\n" + summary
            } else {
                text(row.id.title, 24, y + 18, 14, .bold, .left, 233)
                text(row.action, 24, y + 42, 12, .medium, .left, 229, row.fetching ? ink : 0xa43320)
                let summary = row.id.title + " · " + row.action
                if !row.fetching {
                    symbol("chevron.right", boxRect(268, y + 27, 8, 12), ink)
                    tips.append(Tip(box: boxRect(16, y, 270, row.height), label: summary, connect: row.id))
                }
                label += "\n" + summary
            }
            y += row.height
        }
        if let activity = overview.activity { accountWeek(activity, at: y, tips: &tips, label: &label) }
        let foot = overview.footerY
        dash(foot)
        let note: String
        if overview.hasReadings {
            note = TimeZone.current.identifier
        } else if overview.waitingForFirstReading {
            note = L10n.text("正在读取额度…", "Reading allowances…")
        } else {
            note = L10n.text("点选来源以继续", "Select a source to continue")
        }
        text(note, 24, foot + 17, 11, .medium, .left, 180, ink, true)
        if overview.sample { text("DEMO", 278, foot + 17, 11.5, .heavy, .right, 60, 0xa43320, true) }
        if options.contains(.footer), let newest {
            barcode(dateText(newest, "yyMMddHHmm", .current), foot, false)
            stamp(
                Mark(overview.sample ? L10n.text("样票", "DEMO") : L10n.text("额度", "PLAN"), "PLANS", ""), foot)
        }
    }

    private func accountWeek(
        _ activity: AccountActivity, at y: Double, tips: inout [Tip], label: inout String
    ) {
        dash(y)
        let heading = L10n.text("Codex 账户 · 近 7 日", "Codex account · 7 days")
        text(heading, 24, y + 17, 12.5, .bold, .left, 187)
        text("Token", 278, y + 17, 11, .semibold, .right, 64, ink, true)
        label += "\n" + heading
        let peak = activity.days.compactMap(\.tokens).max() ?? 0
        let pitch = 254.0 / Double(activity.days.count)
        for (i, day) in activity.days.enumerated() {
            let x = 24 + (Double(i) + 0.5) * pitch
            if let value = day.tokens {
                let h = value == 0 ? 0 : max(1, Double(value) / Double(max(1, peak)) * 33)
                fill(boxRect(x - 10, y + 64 - h, 20, h))
                if value == 0 { text("0", x, y + 56, 10, .medium, .center) }
            } else {
                text("—", x, y + 56, 11, .medium, .center)
            }
            text(
                String(day.date.suffix(5)).replacingOccurrences(of: "-", with: "/"), x, y + 76, 9.5, .medium,
                .center, pitch - 1, ink, true)
            let value = day.tokens.map { String($0) + " Token" } ?? L10n.text("未提供", "Not reported")
            let detail = day.date + " · " + value
            tips.append(Tip(box: boxRect(x - pitch / 2, y + 28, pitch, 56), label: detail))
            label += "\n" + detail
        }
        let last = activity.days.last
        text(L10n.text("峰值 ", "Peak ") + countText(peak), 24, y + 96, 11, .semibold, .left, 126, ink, true)
        if let last {
            let date = last.date.suffix(5).replacingOccurrences(of: "-", with: "/")
            text(date + "  " + countText(last.tokens), 278, y + 96, 11, .semibold, .right, 126, ink, true)
        }
    }
}
