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
    var hasUsage: Bool { (activity?.tokens ?? 0) > 0 }
    var height: Double { blocks.reduce(hasUsage ? 21 : 0) { $0 + $1.height } }

    var blocks: [Block] {
        var result = [Block]()
        let total = hasUsage ? countText(activity?.tokens) + " Token" : "—"
        let agents = display.sections.contains(.agents)
        let models = display.sections.contains(.models)
        // Nest model lines under the existing agent subtotal when both views
        // have the same grouping. A gateway or model regrouping gets its own block.
        let nested = agents && models && display.grouping == .agent
        if agents {
            let title = hasUsage ? L10n.text("今日合计", "Daily total") : OverviewSection.agents.title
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

    private var summaries: [Line] {
        guard let activity else { return [] }
        return activity.groups(by: .agent).map { subtotal($0, of: activity) }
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
                if display.charts.contains(.agentShare) {
                    line.share = Double(group.tokens) / Double(activity.tokens)
                }
                if display.charts.contains(.hours(agent)) { line.hours = group.usage.hours }
            }
        }
        return line
    }

    private func details(_ activity: AgentActivity) -> [Line] {
        let grouping = display.grouping
        let groups = activity.groups(by: grouping)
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
                    display.charts.contains(.modelHours) && entry.model != nil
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
            text(block.title, 24, top + 18, 12.5, .bold, .left, 155)
            text(block.trailing, 278, top + 18, 12, .bold, .right, 96)
            label += "\n" + block.title + "  " + block.trailing
            top += 31
            for line in block.lines {
                localLine(line, at: top, tips: &tips, label: &label)
                top += line.height
            }
            top += 7
        }
        guard let activity = section.activity, section.hasUsage else { return }
        let note = L10n.text("会话用量不等于套餐扣费", "Session usage ≠ billed usage")
        text(note, 24, top + 7, 10.5, .medium, .left, 202)
        text(dateText(activity.readAt, "HH:mm", .current), 278, top + 7, 10.5, .medium, .right, 45, ink, true)
        label += "\n" + note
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
        for (hour, value) in hours.enumerated() {
            let x = 24 + Double(hour) * pitch
            if value > 0 {
                let h = max(1, Double(value) / Double(highest) * 25)
                fill(boxRect(x + 1, y + 27 - h, pitch - 2, h))
                let detail = title + " · " + String(format: "%02d:00", hour) + " · \(value) Token"
                label += "\n" + detail
                tips.append(Tip(box: boxRect(x, y, pitch, 29), label: detail))
            }
            if hour % 6 == 0 || hour == 23 {
                text(
                    String(format: "%02d", hour), x + pitch / 2, y + 36, 9.5, .medium, .center, 16, ink, true)
            }
        }
    }
}
