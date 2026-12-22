import AppKit
import ReceiptCore

extension Machine {
    func resetSessions(_ agent: LocalAgent) {
        guard canSelectPlan else { return }
        prefs.agentFolders.removeValue(forKey: agent.rawValue)
        if prefs.agents.contains(agent) { reloadAgents() }
    }

    func chooseSessions(_ agent: LocalAgent) {
        guard canSelectPlan else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = prefs.agentFolders[agent.rawValue] ?? agent.sessions
        panel.message = L10n.text(
            "选择 \(agent.title) 的 sessions 目录。仅在开启用量统计后读取。",
            "Choose the \(agent.title) sessions folder. Read only when this agent is enabled.")
        panel.level = .floating
        guard withModal({ panel.runModal() }) == .OK, let url = panel.url else { return }
        prefs.agentFolders[agent.rawValue] = url
        if prefs.agents.contains(agent) { reloadAgents() }
    }

    func toggleAgent(_ agent: LocalAgent) {
        guard canSelectPlan, !demo else { return }
        if !prefs.agents.insert(agent).inserted { prefs.agents.remove(agent) }
        reloadAgents()
    }

    private func reloadAgents() {
        agentTask?.cancel()
        agentTask = nil
        agentReader = nil
        localActivity = nil
        if hasAgents || !plans.live.isEmpty {
            viewOverview()
        } else {
            showingPlanDetails = hasPlan
            invalidatePaper()
            show()
            updateStatus()
        }
    }

    func refreshAgents(force: Bool = false) {
        guard hasAgents, agentTask == nil else { return }
        let now = Date()
        if let date = localActivity?.readAt {
            if !Calendar.current.isDate(date, inSameDayAs: now) || date > now {
                localActivity = nil
            } else if !force && now.timeIntervalSince(date) < Double(prefs.minutes * 60) {
                return
            }
        }
        if agentReader == nil {
            let folders = prefs.agents.map { agent in
                let folder = testing ? temporary.appendingPathComponent(agent.rawValue) : agent.sessions
                return (agent, prefs.agentFolders[agent.rawValue] ?? folder)
            }
            agentReader = AgentLogReader(folders: Dictionary(uniqueKeysWithValues: folders))
        }
        guard let reader = agentReader else { return }
        agentTask = Task(priority: .utility) { [weak self] in
            let report = try? await reader.read(now: now)
            guard !Task.isCancelled, let self, self.agentReader === reader else { return }
            self.agentTask = nil
            self.localActivity = report
            self.updateStatus()
            self.updateOverview()
        }
    }

    func changeDisplay(_ update: (inout OverviewDisplay) -> Void) {
        guard canSelectPlan, !demo else { return }
        update(&prefs.display)
        if showingOverview && visible {
            updateOverview(open: scene.state == .torn)
        } else {
            viewOverview()
        }
    }
}
