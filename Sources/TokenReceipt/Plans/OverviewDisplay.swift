import ReceiptCore

enum OverviewSection: String, CaseIterable, Codable {
    case plans, agents, models

    static var agentAndModels: String { L10n.text("Agent 与模型", "Agents & Models") }

    var title: String {
        switch self {
        case .plans: return L10n.text("订阅额度", "Plan allowances")
        case .agents: return L10n.text("Agent 用量", "Agent usage")
        case .models: return L10n.text("模型明细", "Model breakdown")
        }
    }
}

enum OverviewChart: Hashable, Codable {
    case balance(PlanID)
    case accountWeek
    case agentShare
    case hours(LocalAgent)
    case modelShare
    case modelHours

    var title: String {
        switch self {
        case .balance(let id): return id.title + L10n.text(" · 剩余进度", " · Remaining bar")
        case .accountWeek: return L10n.text("Codex 账户 · 近 7 日", "Codex account · 7 days")
        case .agentShare: return L10n.text("各 Agent 用量占比", "Share by agent")
        case .hours(let agent): return agent.title + L10n.text(" · 今日每小时", " · Hourly today")
        case .modelShare: return L10n.text("组内用量占比", "Share within each group")
        case .modelHours: return L10n.text("逐项显示今日每小时", "Hourly per agent and model")
        }
    }
}

struct OverviewDisplay: Codable, Equatable {
    var sections: Set<OverviewSection> = [.plans, .agents]
    var charts = Set(PlanID.allCases.map(OverviewChart.balance))
    var grouping = AgentGrouping.agent
}

/// Settings and the printed receipt use the same availability rules.
/// Preferences survive a missing reading without fabricating a time series.
struct OverviewSources {
    let rows: [PlanOverview.Row]
    let agents: Set<LocalAgent>
    let activity: AgentActivity?

    var sections: [OverviewSection] {
        var available = [OverviewSection]()
        if !rows.isEmpty { available.append(.plans) }
        if !agents.isEmpty {
            available.append(.agents)
            if activity?.routes.keys.contains(where: { $0.model != nil }) == true
                || activity?.history.routes7d.keys.contains(where: { $0.model != nil }) == true
            {
                available.append(.models)
            }
        }
        return available
    }

    func charts(for section: OverviewSection, grouping: AgentGrouping) -> [OverviewChart] {
        switch section {
        case .plans:
            return rows.flatMap { row -> [OverviewChart] in
                var charts = [OverviewChart]()
                if row.hasProportion { charts.append(.balance(row.id)) }
                if row.id == .codex && row.snapshot?.accountActivity != nil { charts.append(.accountWeek) }
                return charts
            }
        case .agents:
            guard let activity else { return [] }
            let reporting = Set(activity.routes.keys.map(\.agent))
            var charts: [OverviewChart] = reporting.count > 1 ? [.agentShare] : []
            charts += LocalAgent.allCases.filter(reporting.contains).map(OverviewChart.hours)
            return charts
        case .models:
            guard let activity, activity.routes.keys.contains(where: { $0.model != nil }) else { return [] }
            var charts: [OverviewChart] = [.modelHours]
            if activity.groups(by: grouping).contains(where: { $0.entries.count > 1 }) {
                charts.insert(.modelShare, at: 0)
            }
            return charts
        }
    }

    func visibleSections(_ display: OverviewDisplay) -> Set<OverviewSection> {
        // Never print a hidden balance when an agent stops reporting at midnight.
        display.sections.intersection(sections)
    }

    func receipt(_ display: OverviewDisplay) -> PlanOverview {
        let visible = visibleSections(display)
        var settings = display
        settings.sections = visible
        let supported = visible.flatMap { charts(for: $0, grouping: display.grouping) }
        settings.charts.formIntersection(supported)
        let plans: [PlanOverview.Row] =
            visible.contains(.plans)
            ? rows.map { row in
                var copy = row
                copy.showBar = settings.charts.contains(.balance(row.id))
                return copy
            } : []
        var overview = PlanOverview(rows: plans, showAccountWeek: settings.charts.contains(.accountWeek))
        if visible.contains(.agents) || visible.contains(.models) {
            overview.local = AgentSection(activity: activity, display: settings)
        }
        return overview
    }
}
