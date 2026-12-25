import AppKit
import ReceiptCore

/// Both sections describe the same local events. Only one heading carries
/// the grand total, even when the user prints both sections together.
struct AgentSection: Equatable {
    struct Line {
        let title: String
        var mark: Brand?
        var tokens: Int64?
        var caption: String?
        var share: Double?
        var hours: [Int64]?
        var primary = false

        var height: Double {
            22 + (caption == nil ? 0 : 16) + (hours == nil ? 0 : 45)
        }
    }

    struct Block {
        let title: String
        let trailing: String
        let lines: [Line]
        var height: Double { lines.reduce(38.0) { $0 + $1.height } }
    }

    let activity: AgentActivity?
    let display: OverviewDisplay
    var usingWeekFallback: Bool {
        (activity?.tokens ?? 0) == 0 && (activity?.history.tokens7d ?? 0) > 0
    }
    var hasUsage: Bool {
        (activity?.tokens ?? 0) > 0 || (activity?.history.tokens7d ?? 0) > 0
    }
    fileprivate var heroTokens: Int64 {
        usingWeekFallback ? (activity?.history.tokens7d ?? 0) : (activity?.tokens ?? 0)
    }
    fileprivate var heroTitle: String {
        usingWeekFallback
            ? L10n.text("近 7 日合计", "7-day total")
            : L10n.text("今日合计", "Daily total")
    }
    fileprivate var heroSublines: [(String, String)] {
        guard let activity, hasUsage else { return [] }
        var rows = [(String, String)]()
        let history = activity.history
        if !usingWeekFallback && history.tokens7d > activity.tokens {
            rows.append((L10n.text("近 7 日累计", "7-day total"), countText(history.tokens7d)))
        }
        if let rate = history.cacheHitRate {
            let pct = String(format: "%.1f%%", rate * 100)
            let value = pct + " · " + L10n.text("省 ", "saved ") + countText(history.cached7d)
            rows.append((L10n.text("缓存命中", "Cache hit"), value))
        }
        if history.tasksCompleted > 0 || history.toolCalls > 0 {
            let value = L10n.text(
                "\(history.tasksCompleted) 任务 · \(history.toolCalls) 工具",
                "\(history.tasksCompleted) tasks · \(history.toolCalls) calls")
            rows.append((L10n.text("对话执行", "Activity"), value))
        }
        return rows
    }
    fileprivate var showRhythmCharts: Bool {
        guard let activity else { return false }
        return activity.history.activeDays14 >= 2
    }
    private var chartsHeight: Double {
        guard showRhythmCharts, let activity else { return 0 }
        let hourly = activity.history.peakHour != nil ? 64.0 : 0
        return 12 + 64 + hourly
    }
    private var heroHeight: Double {
        guard hasUsage else { return 0 }
        return 36 + Double(heroSublines.count) * 16 + 18
    }
    var height: Double {
        blocks.reduce(heroHeight + chartsHeight) { $0 + $1.height }
    }

    var blocks: [Block] {
        var result = [Block]()
        let total = hasUsage ? countText(heroTokens) + " Token" : "—"
        let agents = display.sections.contains(.agents)
        let models = display.sections.contains(.models)
        // Nest model lines under the existing agent subtotal when both views
        // have the same grouping. A gateway or model regrouping gets its own block.
        let nested = agents && models && display.grouping == .agent
        if agents {
            let title =
                hasUsage
                ? (nested ? L10n.text("Agent / 模型", "Agent / Model") : OverviewSection.agents.title)
                : OverviewSection.agents.title
            let lines = nested ? (activity.map(details) ?? []) : summaries
            result.append(Block(title: title, trailing: total, lines: lines + notices))
        }
        if models && !nested, let activity {
            let title = OverviewSection.models.title
            result.append(
                Block(
                    title: title, trailing: agents ? display.grouping.title : total,
                    lines: details(activity) + (agents ? [] : notices)))
        }
        return result
    }

    private func activeGroups(_ activity: AgentActivity, by grouping: AgentGrouping) -> [AgentActivity.Group]
    {
        usingWeekFallback ? activity.history.groups7d(by: grouping) : activity.groups(by: grouping)
    }

    private var activeTotal: Int64 { heroTokens }

    private var summaries: [Line] {
        guard let activity else { return [] }
        return activeGroups(activity, by: .agent).map { subtotal($0, of: activity) }
    }

    private func subtotal(
        _ group: AgentActivity.Group, of activity: AgentActivity, by grouping: AgentGrouping = .agent
    ) -> Line {
        let first = group.entries.first
        var line = Line(title: group.name, tokens: group.tokens, primary: true)
        switch grouping {
        case .provider: line.mark = .provider(group.name)
        case .model: line.mark = .model(first?.model)
        case .agent:
            guard let agent = first?.agent else { return line }
            line.mark = agent.brand
            if display.sections.contains(.agents) {
                if display.charts.contains(.agentShare), activeTotal > 0 {
                    line.share = Double(group.tokens) / Double(activeTotal)
                }
                if !usingWeekFallback && display.charts.contains(.hours(agent)) {
                    line.hours = group.usage.hours
                }
            }
        }
        return line
    }

    private func details(_ activity: AgentActivity) -> [Line] {
        let grouping = display.grouping
        let groups = activeGroups(activity, by: grouping)
        var lines = [Line]()
        let groupLimit = 4
        let entryLimit = 3
        for group in groups.prefix(groupLimit) {
            let head = subtotal(group, of: activity, by: grouping)
            lines.append(head)
            let shares = display.charts.contains(.modelShare) && group.entries.count > 1
            for entry in group.entries.prefix(entryLimit) {
                let caption = grouping == .provider ? nil : entry.providers.joined(separator: " / ")
                let onlyEntry = group.entries.count == 1
                let hourly =
                    !usingWeekFallback && display.charts.contains(.modelHours) && entry.model != nil
                    && !(onlyEntry && head.hours != nil)
                let mark = grouping == .agent ? Brand.model(entry.model) : entry.agent.brand
                lines.append(
                    Line(
                        title: entry.title(grouping), mark: mark,
                        tokens: onlyEntry ? nil : entry.usage.tokens,
                        caption: caption?.isEmpty == false ? caption : nil,
                        share: shares ? Double(entry.usage.tokens) / Double(group.tokens) : nil,
                        hours: hourly ? entry.usage.hours : nil))
            }
            if group.entries.count > entryLimit {
                let rest = group.entries.dropFirst(entryLimit).reduce(Int64(0)) { $0 + $1.usage.tokens }
                lines.append(
                    Line(
                        title: L10n.text("其余明细", "Other entries"), tokens: rest,
                        share: shares ? Double(rest) / Double(group.tokens) : nil))
            }
        }
        if groups.count > groupLimit {
            lines.append(
                Line(
                    title: L10n.text("其余分组", "Other groups"),
                    tokens: groups.dropFirst(groupLimit).reduce(0) { $0 + $1.tokens }, primary: true))
        }
        return lines
    }

    private var notices: [Line] {
        guard let activity else { return [Line(title: L10n.text("正在读取…", "Reading…"))] }
        return LocalAgent.allCases.compactMap { agent in
            guard let issue = activity.issues[agent] else { return nil }
            if usingWeekFallback && issue == .noUsage
                && activity.history.routes7d.keys.contains(where: { $0.agent == agent })
            {
                return nil
            }
            return Line(title: agent.title + " · " + issue.title, mark: agent.brand, primary: true)
        }
    }
}

extension AgentActivity.Issue {
    var title: String {
        switch self {
        case .missingDirectory: return L10n.text("未找到会话目录", "Session folder not found")
        case .noUsage: return L10n.text("今天暂无用量记录", "No usage recorded today")
        case .partial: return L10n.text("部分记录无法统计", "Some records unavailable")
        case .needsZstd: return L10n.text("需 zstd 或新版 Node.js", "Needs zstd or newer Node.js")
        }
    }
}

extension Pen {
    func localSection(_ section: AgentSection, at y: Double, tips: inout [Tip], label: inout String) {
        var top = y
        for (index, block) in section.blocks.enumerated() {
            if index > 0 { dash(top) }
            let headerTrailing =
                (section.hasUsage && block.trailing.hasSuffix("Token")) ? "Token" : block.trailing
            text(block.title, 24, top + 16, 11, .semibold, .left, 155, 0x383830)
            text(headerTrailing, 278, top + 16, 10.5, .medium, .right, 96, 0x555249, true)
            label += "\n" + block.title + "  " + block.trailing
            top += 31
            for line in block.lines {
                localLine(line, at: top, tips: &tips, label: &label)
                top += line.height
            }
            top += 7
        }
        guard let activity = section.activity, section.hasUsage else { return }
        // Double accounting rule -> single giant hero total (pure POS receipt climax).
        for dy in [0.0, 3.0] { fill(boxRect(24, top + dy, 254, 0.78)) }
        text(section.heroTitle, 24, top + 21, 14.5, .heavy, .left, 118, ink, false, 0.5)
        text(countText(section.heroTokens), 278, top + 20, 22, .heavy, .right, 134, ink, true, -0.5)
        label += "\n" + section.heroTitle + "  " + countText(section.heroTokens) + " Token"
        top += 36
        for (caption, value) in section.heroSublines {
            text(caption, 24, top + 7, 10.5, .medium, .left, 100, 0x555249)
            text(value, 278, top + 7, 10.5, .semibold, .right, 160, ink, true)
            label += "\n" + caption + " · " + value
            top += 16
        }
        let note = L10n.text("会话用量不等于套餐扣费", "Session usage ≠ billed usage")
        text(note, 24, top + 8, 9.8, .medium, .left, 202, 0x555249)
        text(
            dateText(activity.readAt, "HH:mm", .current), 278, top + 8, 9.8, .medium, .right, 45, 0x555249,
            true)
        label += "\n" + note
        top += 18

        if section.showRhythmCharts {
            dash(top + 4)
            top += 12
            rhythmDaysChart(activity.history.days14, at: top, tips: &tips, label: &label)
            top += 64
            if activity.history.peakHour != nil {
                rhythmHoursChart(activity.history.hours7d, at: top, tips: &tips, label: &label)
            }
        }
    }

    private func localLine(_ line: AgentSection.Line, at y: Double, tips: inout [Tip], label: inout String) {
        let left = brand(line.mark, x: line.primary ? 24 : 39, y: y + 10, size: line.primary ? 14 : 11)
        let right = line.share != nil ? 121.0 : (line.tokens == nil ? 278 : 208)
        text(
            line.title, left, y + 10, line.primary ? 13 : 11.5,
            line.primary ? .bold : .medium, .left, right - left, overflow: .truncateTail)
        var detail = line.title
        if let tokens = line.tokens {
            text(
                countText(tokens), 278, y + 10, line.primary ? 13 : 11.5,
                line.primary ? .bold : .medium, .right, 66, ink, true)
            detail += " · \(tokens) Token"
        }
        if let share = line.share {
            let percentage = String(format: "%.1f%%", share * 100)
            fill(boxRect(127, y + 7, 40, 6), ink, 0.14)
            fill(boxRect(127, y + 7, 40 * share, 6))
            text(percentage, 208, y + 10, 10.5, .medium, .right, 39, ink, true)
            detail += " · " + percentage
        }
        if let caption = line.caption {
            text(caption, left, y + 27, 10.5, .medium, .left, 278 - left, overflow: .truncateTail)
            detail += " · " + caption
        }
        let mainHeight = line.height - (line.hours == nil ? 0 : 45)
        tips.append(Tip(box: boxRect(24, y, 254, mainHeight), label: detail))
        label += "\n" + detail
        if let hours = line.hours {
            hourlyUsage(hours, title: line.title, at: y + mainHeight, tips: &tips, label: &label)
        }
    }

    private func hourlyUsage(
        _ hours: [Int64], title: String, at y: Double, tips: inout [Tip], label: inout String
    ) {
        guard let highest = hours.max(), highest > 0 else { return }
        let pitch = 254.0 / Double(hours.count)
        label += "\n" + title + L10n.text(" · 每小时 Token", " · Tokens per hour")
        fill(boxRect(24, y + 27, 254, 0.7), ink, 0.55)
        for (hour, value) in hours.enumerated() {
            let x = 24 + Double(hour) * pitch
            let cx = x + pitch / 2
            if value > 0 {
                let h = max(1.5, Double(value) / Double(highest) * 24)
                fill(boxRect(x + 1.5, y + 27 - h, pitch - 3, h), ink, value == highest ? 1 : 0.84)
                let detail = title + " · " + String(format: "%02d:00", hour) + " · \(value) Token"
                label += "\n" + detail
                tips.append(Tip(box: boxRect(x, y, pitch, 29), label: detail))
            } else {
                line(boxRect(cx - 1.35, y + 22, 2.7, 2.7), 1.35, ink, 0.8)
            }
            if hour % 6 == 0 || hour == 23 {
                text(
                    String(format: "%02d", hour), cx, y + 36, 9.2, .medium, .center, 16, 0x555249, true)
            }
        }
    }

    private func rhythmDaysChart(
        _ days: [AgentActivity.DayBucket], at y: Double, tips: inout [Tip], label: inout String
    ) {
        guard !days.isEmpty, let peak = days.max(by: { $0.tokens < $1.tokens }), peak.tokens > 0 else {
            return
        }
        let title = L10n.text("近 14 日 · 每天", "14 Days · Daily")
        let peakDate = String(peak.date.suffix(5)).replacingOccurrences(of: "-", with: "/")
        let peakText = L10n.text("峰值 ", "Peak ") + peakDate + "  " + countText(peak.tokens)
        text(title, 24, y + 9, 10.5, .semibold, .left, 118, ink)
        text(peakText, 278, y + 9, 9.8, .medium, .right, 134, 0x555249, true)
        label += "\n" + title + " · " + peakText
        let base = y + 46
        let maxH = 26.0
        for guideY in [base - maxH, base - maxH / 2] {
            for j in 0..<64 { fill(boxRect(24 + 4 * Double(j), guideY, 1.4, 0.7), ink, 0.25) }
        }
        fill(boxRect(24, base, 254, 0.75), ink, 0.6)
        let pitch = 254.0 / Double(days.count)
        let bw = min(12.0, pitch * 0.62)
        for (index, day) in days.enumerated() {
            let cx = 24 + (Double(index) + 0.5) * pitch
            if day.tokens > 0 {
                let h = max(2.2, Double(day.tokens) / Double(peak.tokens) * maxH)
                fill(boxRect(cx - bw / 2, base - h, bw, h), ink, day.tokens == peak.tokens ? 1 : 0.85)
                if index == days.count - 1 {
                    for sy in stride(from: base - h, to: base, by: 2.6) {
                        fill(boxRect(cx - bw / 2, sy, bw, 0.65), 0xffffff, 0.58)
                    }
                }
            } else {
                line(boxRect(cx - 1.5, base - 5.2, 3.0, 3.0), 1.5, ink, 0.85)
            }
            if index == 0 || index == 4 || index == 8 || index == 10 || index == days.count - 1 {
                let shortDay = String(day.date.suffix(2))
                text(
                    shortDay, max(30, min(272, cx)), base + 9, 9.2, .medium, .center, 18, 0x555249, true,
                    0, nil, day.tokens > 0 ? 1 : 0.55)
            }
            let detail = day.date + " · \(day.tokens) Token"
            tips.append(Tip(box: boxRect(cx - pitch / 2, y + 18, pitch, 34), label: detail))
        }
    }

    private func rhythmHoursChart(
        _ hours: [Int64], at y: Double, tips: inout [Tip], label: inout String
    ) {
        guard let best = hours.enumerated().max(by: { $0.element < $1.element }), best.element > 0 else {
            return
        }
        let title = L10n.text("作息 · 每小时", "Rhythm · Hourly")
        let peakText =
            L10n.text("峰值 ", "Peak ") + String(format: "%02d:00", best.offset) + "  "
            + countText(best.element)
        text(title, 24, y + 9, 10.5, .semibold, .left, 118, ink)
        text(peakText, 278, y + 9, 9.8, .medium, .right, 134, 0x555249, true)
        label += "\n" + title + " · " + peakText
        let base = y + 46
        let maxH = 26.0
        for guideY in [base - maxH, base - maxH / 2] {
            for j in 0..<64 { fill(boxRect(24 + 4 * Double(j), guideY, 1.4, 0.7), ink, 0.25) }
        }
        fill(boxRect(24, base, 254, 0.75), ink, 0.6)
        let pitch = 254.0 / Double(hours.count)
        let bw = pitch * 0.64
        for (hour, value) in hours.enumerated() {
            let cx = 24 + (Double(hour) + 0.5) * pitch
            if value > 0 {
                let h = max(2.2, Double(value) / Double(best.element) * maxH)
                fill(boxRect(cx - bw / 2, base - h, bw, h), ink, hour == best.offset ? 1 : 0.84)
            } else {
                line(boxRect(cx - 1.35, base - 4.8, 2.7, 2.7), 1.35, ink, 0.8)
            }
            if hour % 6 == 0 || hour == 23 {
                text(
                    String(format: "%02d", hour), cx, base + 9, 9.2, .medium, .center, 18, 0x555249, true,
                    0, nil, value > 0 ? 1 : 0.55)
            }
            if value > 0 {
                let detail = String(format: "%02d:00", hour) + " · \(value) Token"
                tips.append(Tip(box: boxRect(cx - pitch / 2, y + 18, pitch, 34), label: detail))
            }
        }
    }
}
