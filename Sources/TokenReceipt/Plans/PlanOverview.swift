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
        static let headingHeight = 24.0
        static let groupHeight = 18.0
        var windowHeight: Double { showBar ? 22 : 18 }
        var summaryTimeY: Double { showBar ? 33 : 28 }
        var height: Double {
            guard let snapshot else { return 58 }
            let groups = snapshot.modelAllowances
            guard !groups.isEmpty else { return summaryTimeY + 15 }
            return Self.headingHeight + Double(groups.count) * Self.groupHeight
                + Double(snapshot.windows.count) * windowHeight + 6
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
    static let headingY = 114.0
    static let headingHeight = 26.0
    var plansY: Double { Self.headingY + (rows.isEmpty ? 0 : Self.headingHeight) }
    var agentsY: Double { rows.reduce(plansY) { $0 + $1.height } + accountWeekHeight }
    var footerY: Double {
        if noVisibleSections { return 166 }
        guard let local else { return agentsY }
        return agentsY + Self.headingHeight + local.height
    }
    func height(footer: Bool) -> Double { footerY + (footer && hasReadings ? 120 : 40) }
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
        if let newest {
            let stamp = dateText(newest, L10n.text("yyyy/MM/dd  HH:mm", "d MMM yyyy  HH:mm"), .current)
            let origin =
                overview.sample
                ? L10n.text("演示数据", "Demo data") : L10n.text("本机汇总", "Local summary")
            text(origin + "  ·  " + stamp, 151, 97, 10.5, .medium, .center, 254, 0x383830, true)
        }
        dash(110)
        if overview.noVisibleSections {
            label = L10n.text("当前没有可显示的栏目", "No visible sections")
            text(label, 151, 138, 15, .bold, .center, 254)
        } else if !overview.rows.isEmpty {
            let left = L10n.text("剩余额度", "Remaining")
            let heading = OverviewSection.plans.title
            sectionHeader(heading, left, at: PlanOverview.headingY)
            label = heading + " · " + left
        }
        var y = overview.plansY
        for (index, row) in overview.rows.enumerated() {
            if index > 0 { dash(y) }
            if let s = row.snapshot, let focus = s.focus {
                let groups = s.modelAllowances
                let time = row.timestamp(s)
                if groups.isEmpty {
                    let summary =
                        allowanceSummary(s, focus, row: row, at: y, now: newest ?? s.fetchedAt)
                        + " · " + time
                    let height = row.failure == nil ? row.height : row.summaryTimeY - 12
                    tips.append(Tip(box: boxRect(24, y, 254, max(16, height)), label: summary))
                    label += "\n" + summary
                } else {
                    label += "\n" + s.plan + " · " + time
                    modelAllowanceRows(
                        s, groups, row: row, at: y, now: newest ?? s.fetchedAt, tips: &tips, label: &label)
                }
                if let failure = row.failure {
                    let timeY = y + (groups.isEmpty ? row.summaryTimeY : 12)
                    text(time, 278, timeY, 9.8, .medium, .right, 118, 0xa43320, true)
                    let retry = [s.plan, failure.message, L10n.text("点此重试", "Click to retry")]
                    tips.append(
                        Tip(
                            box: boxRect(157, timeY - 10, 124, 20),
                            label: retry.joined(separator: " · "), action: .connect(row.id)))
                }
            } else {
                let x = brand(row.id.brand, y: y + 17, size: 14)
                text(row.id.title, x, y + 17, 13.5, .bold, .left, 257 - x)
                text(row.action, 24, y + 38, 11.5, .medium, .left, 229, row.fetching ? ink : 0xa43320)
                let summary = row.id.title + " · " + row.action
                if !row.fetching {
                    symbol("chevron.right", boxRect(268, y + 24, 8, 12), ink)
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
            let basis =
                local.usingWeekFallback
                ? L10n.text("近 7 日 · 会话统计", "7 days · Sessions")
                : L10n.text("今日 Token · 会话统计", "Today · Sessions")
            sectionHeader(heading, basis, at: overview.agentsY, rule: !overview.rows.isEmpty)
            label += (label.isEmpty ? "" : "\n") + heading + " · " + basis
            localSection(local, at: overview.agentsY + PlanOverview.headingHeight, tips: &tips, label: &label)
        }
        let foot = overview.footerY
        dash(foot)
        let hasFooterArt = overview.hasReadings && options.contains(.footer) && newest != nil
        if hasFooterArt, let newest {
            let (stampMark, slogan) = dynamicFooter(overview)
            text(
                "*  " + slogan + "  *", 151, foot + 18, 11.5, .semibold, .center, 250, ink, false, 0.9)
            barcode(dateText(newest, "yyMMddHHmm", .current), foot, false)
            stamp(stampMark, foot)
            text(TimeZone.current.identifier, 151, foot + 101, 9.8, .medium, .center, 220, 0x555249, true)
        } else {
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
        }
    }

    private func dynamicFooter(_ overview: PlanOverview) -> (Mark, String) {
        let local = overview.local != nil
        if overview.sample {
            return (
                Mark(L10n.text("样票", "DEMO"), local ? "USAGE" : "PLANS", ""),
                L10n.text("凭此小票，可再问一句", "Keep this receipt for one more prompt")
            )
        }
        if overview.rows.contains(where: { $0.snapshot?.restricted == true }) {
            return (
                Mark(L10n.text("已限流", "LIMIT"), "HOLD", ""),
                L10n.text("额度触顶，喝口水等重置", "Limit reached. Take a breather.")
            )
        }
        if let history = overview.local?.activity?.history,
            let night = history.nightShare, night >= 0.55,
            let peak = history.peakHour, peak.hour >= 22 || peak.hour <= 4
        {
            return (
                Mark(L10n.text("夜猫子", "NIGHT"), String(format: "%02d:00", peak.hour), ""),
                L10n.text("夜深了，缓存还在发热", "Late night, hot prompt cache")
            )
        }
        if let history = overview.local?.activity?.history,
            let rate = history.cacheHitRate, rate >= 0.85
        {
            return (
                Mark(L10n.text("缓存王", "CACHE"), "\(Int((rate * 100).rounded()))%", ""),
                L10n.text("高命中省流，稳步推进", "Hot cache keeping context light")
            )
        }
        return (
            Mark(L10n.text("已出单", "READY"), local ? "USAGE" : "PLANS", ""),
            L10n.text("凭此小票，可再问一句", "Keep this receipt for one more prompt")
        )
    }

    private func sectionHeader(_ title: String, _ unit: String, at y: Double, rule: Bool = false) {
        if rule { dash(y + 1) }
        let cy = y + 15
        text(title, 24, cy, 11.5, .semibold, .left, 130, 0x383830)
        text(unit, 278, cy, 10.5, .medium, .right, 120, 0x555249, true)
    }

    private func allowanceSummary(
        _ snapshot: UsageSnapshot, _ focus: UsageWindow, row: PlanOverview.Row, at y: Double, now: Date
    ) -> String {
        let restricted = snapshot.restricted == true
        let left = restricted ? L10n.text("已受限", "Restricted") : focus.left
        let valueColor = restricted || focus.fraction.map { $0 >= 1 } == true ? 0xa43320 : ink
        let x = brand(row.id.brand, y: y + 14, size: 12.5)
        let displayName =
            row.showBar && row.id == .vercel ? "Vercel Pass" : snapshot.plan
        let titleMaxW = row.showBar ? max(64, 134 - x - 4) : 164 - x
        text(displayName, x, y + 14, 11.5, .bold, .left, titleMaxW, overflow: .truncateTail)
        if row.showBar {
            let remaining = restricted ? 0 : focus.fraction.map { 1 - double($0) }
            inlineAllowanceBar(remaining, x: 134, y: y + 10.5, width: 78, segments: 12, height: 7.5)
        }
        text(left, 278, y + 14, 13, .bold, .right, 62, valueColor, true)
        let reset = focus.compactResetLabel(in: snapshot.tz, now: now)
        let secondary = snapshot.windows.first { $0.id != focus.id }
        let windowNote = secondary.map { $0.title + " " + $0.left } ?? focus.title
        text(windowNote, 24, y + row.summaryTimeY, 10, .medium, .left, 134, 0x555249)
        if row.failure == nil {
            text(reset, 278, y + row.summaryTimeY, 9.8, .medium, .right, 120, 0x555249, true)
        }
        return [snapshot.plan, left, windowNote, focus.resetLabel(in: snapshot.tz)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func modelAllowanceRows(
        _ snapshot: UsageSnapshot, _ groups: [(group: ModelGroup, windows: [UsageWindow])],
        row: PlanOverview.Row, at y: Double, now: Date, tips: inout [Tip], label: inout String
    ) {
        typealias Row = PlanOverview.Row
        let x = brand(row.id.brand, y: y + 12, size: 13)
        text(snapshot.plan, x, y + 12, 13, .bold, .left, 136 - x)
        if row.failure == nil {
            let readAt = L10n.text("手动 ", "Manual ") + dateText(snapshot.fetchedAt, "HH:mm", snapshot.tz)
            text(readAt, 278, y + 12, 9.8, .medium, .right, 92, 0x555249, true)
        }
        var top = y + Row.headingHeight
        for (group, windows) in groups {
            var left = 24.0
            for mark in group.brands { left = brand(mark, x: left, y: top + 9, size: 11) }
            text(
                group.shortName, left, top + 9, 11.5, .bold, .left, 254 - (left - 24), overflow: .truncateTail
            )
            top += Row.groupHeight
            for window in windows {
                let reset = window.resetLabel(in: snapshot.tz)
                let shortReset = window.compactResetLabel(in: snapshot.tz, now: now)
                text(window.periodTitle, 24, top + 9, 10.5, .medium, .left, 42, 0x383830)
                if row.showBar {
                    inlineAllowanceBar(
                        window.fraction.map { 1 - double($0) }, x: 66, y: top + 5.5, width: 76,
                        segments: 12, height: 6.5)
                }
                let color = window.fraction.map { $0 >= 1 } == true ? 0xa43320 : ink
                let valueX = row.showBar ? 194.0 : 148.0
                text(window.left, valueX, top + 9, 11, .bold, .right, 48, color, true)
                text(shortReset, 278, top + 9, 9.6, .medium, .right, 80, 0x555249, true)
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
        let x = brand(.codex, y: y + 17, size: 13)
        text(heading, x, y + 17, 11.5, .bold, .left, 190 - x)
        let peak = activity.days.compactMap(\.tokens).max() ?? 0
        text(
            L10n.text("峰值 ", "Peak ") + countText(peak), 278, y + 17, 10, .medium, .right, 96, 0x555249, true)
        label += "\n" + heading
        fill(boxRect(24, y + 64, 254, 0.7), ink, 0.55)
        let pitch = 254.0 / Double(activity.days.count)
        for (i, day) in activity.days.enumerated() {
            let cx = 24 + (Double(i) + 0.5) * pitch
            if let value = day.tokens {
                if value == 0 {
                    line(boxRect(cx - 1.6, y + 59, 3.2, 3.2), 1.6, ink, 0.9)
                } else {
                    let h = max(2, Double(value) / Double(max(1, peak)) * 32)
                    fill(boxRect(cx - 8, y + 64 - h, 16, h), ink, value == peak ? 1 : 0.84)
                }
            } else {
                fill(boxRect(cx - 2.5, y + 60, 5, 1), ink, 0.5)
            }
            text(
                String(day.date.suffix(5)).replacingOccurrences(of: "-", with: "/"), cx, y + 76, 9.5, .medium,
                .center, pitch - 1, 0x555249, true)
            let value = day.tokens.map { String($0) + " Token" } ?? L10n.text("未提供", "Not reported")
            let detail = day.date + " · " + value
            tips.append(Tip(box: boxRect(cx - pitch / 2, y + 28, pitch, 56), label: detail))
            label += "\n" + detail
        }
        let last = activity.days.last
        if let last {
            let date = last.date.suffix(5).replacingOccurrences(of: "-", with: "/")
            text(
                L10n.text("最新 ", "Latest ") + date + "  " + countText(last.tokens),
                278, y + 96, 10, .medium, .right, 160, 0x555249, true)
        }
    }
}
