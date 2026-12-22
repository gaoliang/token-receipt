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
        var showBar = true

        var hasProportion: Bool {
            guard let snapshot else { return false }
            if !snapshot.modelAllowances.isEmpty { return snapshot.windows.contains { $0.fraction != nil } }
            return snapshot.restricted != true && snapshot.focus?.fraction != nil
        }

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

        // Both layout and drawing walk the same sequence of model headings and limits.
        static let headingHeight = 33.0
        static let groupHeight = 22.0
        var windowHeight: Double { showBar ? 34 : 22 }
        var summaryTimeY: Double { showBar ? 82 : 64 }
        var height: Double {
            guard let snapshot else { return 65 }
            let groups = snapshot.modelAllowances
            guard !groups.isEmpty else { return summaryTimeY + 21 }
            return Self.headingHeight + Double(groups.count) * Self.groupHeight
                + Double(snapshot.windows.count) * windowHeight + 9
        }

        func timestamp(_ reading: UsageSnapshot) -> String {
            let state: String
            if failure != nil {
                state = L10n.text("重试 · 上次", "Retry · Last")
            } else if fetching {
                state = L10n.text("刷新中", "Updating")
            } else {
                state = id == .antigravity ? L10n.text("手动", "Manual") : L10n.text("读取", "Read")
            }
            return state + " " + dateText(reading.reportedAt ?? reading.fetchedAt, "MM/dd HH:mm", reading.tz)
        }
    }
    let rows: [Row]
    var showAccountWeek = false
    var local: AgentSection?
    var hasReadings: Bool { rows.contains { $0.snapshot != nil } || local?.hasUsage == true }
    var noVisibleSections: Bool { rows.isEmpty && local == nil }
    var waitingForFirstReading: Bool {
        !noVisibleSections && !hasReadings && local?.activity == nil && rows.allSatisfy(\.fetching)
    }
    var waitingForUsage: Bool {
        guard rows.isEmpty, let activity = local?.activity, !activity.issues.isEmpty else { return false }
        return activity.issues.values.allSatisfy { $0 == .noUsage }
    }
    var retryTarget: PlanID? {
        guard local?.hasUsage != true, rows.count == 1, let row = rows.first, row.snapshot == nil,
            !row.fetching
        else { return nil }
        return row.id
    }
    var activity: AccountActivity? {
        guard showAccountWeek else { return nil }
        return rows.first { $0.id == .codex }?.snapshot?.accountActivity
    }
    var accountWeekHeight: Double { activity == nil ? 0 : 113 }
    var sample: Bool { rows.contains { $0.snapshot?.origin == .sample } }
    static let headingY = 96.0
    static let headingHeight = 26.0
    var plansY: Double { Self.headingY + (rows.isEmpty ? 0 : Self.headingHeight) }
    var agentsY: Double { rows.reduce(plansY) { $0 + $1.height } + accountWeekHeight }
    var footerY: Double {
        if noVisibleSections { return 160 }
        guard let local else { return agentsY }
        return agentsY + Self.headingHeight + local.height
    }
    func height(footer: Bool) -> Double { footerY + (footer && hasReadings ? 104 : 40) }
}

extension Pen {
    func overviewReceipt(
        _ overview: PlanOverview, _ options: Set<Item>, _ tips: inout [Tip], _ label: inout String
    ) {
        let kind = overview.rows.isEmpty ? "USAGE" : (overview.local == nil ? "PLANS" : "SUMMARY")
        header(plan: kind, badge: overview.sample ? "DEMO" : "AI")
        let newest =
            (overview.rows.compactMap { $0.snapshot?.fetchedAt }
            + [overview.local?.activity?.readAt].compactMap { $0 }).max()
        if overview.noVisibleSections {
            label = L10n.text("当前没有可显示的栏目", "No visible sections")
            dash(PlanOverview.headingY)
            text(label, 151, 128, 15, .bold, .center, 254)
        } else if !overview.rows.isEmpty {
            let left = L10n.text("剩余", "Remaining")
            let date = newest.map { " · " + dateText($0, "MM/dd", .current) } ?? ""
            let heading = OverviewSection.plans.title
            sectionBand(heading, left + date, at: PlanOverview.headingY)
            label = heading + " · " + left + date
        }
        var y = overview.plansY
        for (index, row) in overview.rows.enumerated() {
            if index > 0 { dash(y) }
            if let s = row.snapshot, let focus = s.focus {
                let groups = s.modelAllowances
                let time = row.timestamp(s)
                if groups.isEmpty {
                    let summary = allowanceSummary(s, focus, row: row, at: y) + " · " + time
                    let height = row.failure == nil ? row.height : row.summaryTimeY - 16
                    tips.append(Tip(box: boxRect(24, y, 254, height), label: summary))
                    label += "\n" + summary
                } else {
                    label += "\n" + s.plan + " · " + time
                    modelAllowanceRows(s, groups, row: row, at: y, tips: &tips, label: &label)
                }
                let timeY = y + (groups.isEmpty ? row.summaryTimeY : 20)
                text(time, 278, timeY, 10.5, .medium, .right, 115, row.failure == nil ? ink : 0xa43320, true)
                if let failure = row.failure {
                    let retry = [s.plan, failure.message, L10n.text("点此重试", "Click to retry")]
                    tips.append(
                        Tip(
                            box: boxRect(157, timeY - 15, 126, 30),
                            label: retry.joined(separator: " · "), action: .connect(row.id)))
                }
            } else {
                let x = brand(row.id.brand, y: y + 18, size: 15)
                text(row.id.title, x, y + 18, 14, .bold, .left, 257 - x)
                text(row.action, 24, y + 42, 12, .medium, .left, 229, row.fetching ? ink : 0xa43320)
                let summary = row.id.title + " · " + row.action
                if !row.fetching {
                    symbol("chevron.right", boxRect(268, y + 27, 8, 12), ink)
                    tips.append(
                        Tip(box: boxRect(16, y, 270, row.height), label: summary, action: .connect(row.id)))
                }
                label += "\n" + summary
            }
            y += row.height
        }
        if let activity = overview.activity {
            accountWeek(activity, at: y, tips: &tips, label: &label)
        }
        if let local = overview.local {
            let heading = OverviewSection.agentAndModels
            let basis = L10n.text("今日 Token · 会话统计", "Today · Local tokens")
            sectionBand(heading, basis, at: overview.agentsY)
            label += (label.isEmpty ? "" : "\n") + heading + " · " + basis
            localSection(local, at: overview.agentsY + PlanOverview.headingHeight, tips: &tips, label: &label)
        }
        let foot = overview.footerY
        dash(foot)
        let note: String
        if overview.hasReadings {
            note = TimeZone.current.identifier
        } else if overview.waitingForFirstReading {
            note = L10n.text("正在读取…", "Reading…")
        } else if overview.noVisibleSections {
            note = L10n.text("点「设置」选择要打印的内容", "Open Settings to choose what to print")
        } else if overview.waitingForUsage {
            note = L10n.text("已开启 · 新会话产生用量后自动更新", "Enabled · Updates with activity")
        } else if overview.local != nil {
            note = L10n.text("点「设置」检查会话目录", "Check the session folder in Settings")
        } else {
            note = L10n.text("点选来源以继续", "Select a source to continue")
        }
        if !overview.hasReadings { label += "\n" + note }
        text(note, 24, foot + 17, 11, .medium, .left, overview.sample ? 180 : 254, ink, true)
        if overview.sample { text("DEMO", 278, foot + 17, 11.5, .heavy, .right, 60, 0xa43320, true) }
        if overview.hasReadings, options.contains(.footer), let newest {
            barcode(dateText(newest, "yyMMddHHmm", .current), foot, false)
            let local = overview.local != nil
            let caption = local ? L10n.text("用量", "USAGE") : L10n.text("额度", "PLAN")
            stamp(
                Mark(overview.sample ? L10n.text("样票", "DEMO") : caption, local ? "USAGE" : "PLANS", ""), foot
            )
        }
    }

    private func sectionBand(_ title: String, _ unit: String, at y: Double) {
        let height = PlanOverview.headingHeight - 4
        fill(boxRect(24, y, 254, height), ink, 0.96)
        text(title, 31, y + height / 2, 12.5, .heavy, .left, 112, 0xffffff)
        text(unit, 271, y + height / 2, 10.5, .semibold, .right, 124, 0xffffff)
    }

    private func allowanceSummary(
        _ snapshot: UsageSnapshot, _ focus: UsageWindow, row: PlanOverview.Row, at y: Double
    ) -> String {
        let restricted = snapshot.restricted == true
        let left = restricted ? L10n.text("已受限", "Restricted") : focus.left
        let x = brand(row.id.brand, y: y + 20, size: 17)
        text(snapshot.plan, x, y + 20, 16, .heavy, .left, 186 - x)
        text(left, 278, y + 20, 19, .bold, .right, 88, ink, true)
        let reset = focus.resetLabel(in: snapshot.tz)
        let window =
            snapshot.scope.providerID == PlanID.vercel.rawValue
            ? L10n.text("团队 · ", "Team · ") + focus.title : focus.title
        text(window, 24, y + 42, 11.5, .semibold, .left, 135)
        text(reset, 278, y + 42, 11, .medium, .right, 114, ink, true)
        if row.showBar { allowanceBar(focus.fraction.map { 1 - double($0) }, y + 55) }
        let secondary = snapshot.windows.first { $0.id != focus.id }
        let note = secondary.map { $0.title + "  " + $0.left } ?? ""
        text(note, 24, y + row.summaryTimeY, 11, .medium, .left, 135)
        return [snapshot.plan, left, window, reset, note].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func modelAllowanceRows(
        _ snapshot: UsageSnapshot, _ groups: [(group: ModelGroup, windows: [UsageWindow])],
        row: PlanOverview.Row, at y: Double, tips: inout [Tip], label: inout String
    ) {
        typealias Row = PlanOverview.Row
        let x = brand(row.id.brand, y: y + 20, size: 17)
        text(snapshot.plan, x, y + 20, 16, .heavy, .left, 159 - x)
        var top = y + Row.headingHeight
        for (group, windows) in groups {
            var left = 24.0
            for mark in group.brands { left = brand(mark, x: left, y: top + 10, size: 12) }
            text(group.shortName, left, top + 10, 13, .bold, .left, 278 - left, overflow: .truncateTail)
            top += Row.groupHeight
            for window in windows {
                let reset = window.resetLabel(in: snapshot.tz)
                text(window.periodTitle, 24, top + 9, 11.5, .semibold, .left, 62)
                let color = window.fraction.map { $0 >= 1 } == true ? 0xa43320 : ink
                text(window.left, 141, top + 9, 14, .bold, .right, 54, color, true)
                text(reset, 278, top + 9, 11, .medium, .right, 118, ink, true)
                if row.showBar { allowanceBar(window.fraction.map { 1 - double($0) }, top + 21) }
                let detail = [window.title, window.left, reset].joined(separator: " · ")
                tips.append(Tip(box: boxRect(24, top, 254, row.windowHeight), label: detail))
                label += "\n" + detail
                top += row.windowHeight
            }
        }
    }

    private func accountWeek(
        _ activity: AccountActivity, at y: Double, tips: inout [Tip], label: inout String
    ) {
        dash(y)
        let heading = L10n.text("Codex 账户 · 近 7 日", "Codex account · 7 days")
        let x = brand(.codex, y: y + 17, size: 14)
        text(heading, x, y + 17, 12.5, .bold, .left, 211 - x)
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
