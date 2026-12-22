import ReceiptCore
import SwiftUI

extension SettingsView {
    var dataSettings: some View {
        let sources = machine.overviewSources
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !machine.canSelectPlan {
                    Label(
                        L10n.text("结束打表或导出后可修改数据来源", "Finish metering or exporting to edit sources"),
                        systemImage: "lock")
                } else if !machine.needsSetup && !sources.sections.isEmpty
                    && sources.visibleSections(machine.prefs.display).isEmpty
                {
                    Label(
                        L10n.text(
                            "当前没有可打印的栏目，请选择下方的显示选项。", "No visible data. Choose a section to print below."),
                        systemImage: "eye.slash")
                }
                planSettings(sources)
                agentSettings(sources)
            }
            .disabled(!machine.canSelectPlan)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func planSettings(_ sources: OverviewSources) -> some View {
        let charts = sources.charts(for: .plans, grouping: machine.prefs.display.grouping)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(OverviewSection.plans.title).font(.headline)
                Spacer()
                if !sources.rows.isEmpty {
                    Toggle(L10n.text("在小票上显示额度", "Print allowances"), isOn: model.section(.plans))
                        .toggleStyle(.checkbox)
                }
            }
            GroupBox {
                VStack(spacing: 10) {
                    ForEach(PlanID.allCases, id: \.self) { id in
                        if id != PlanID.allCases.first { Divider() }
                        planRow(id, charts: charts)
                    }
                }.padding(8)
            }
        }
    }

    private func planRow(_ id: PlanID, charts: [OverviewChart]) -> some View {
        let action = machine.planAction(id)
        let plan = machine.plans[id]
        let connected = plan?.provider.origin == .live
        let status = plan?.failure == nil && connected && !action.isBusy
        let balance = OverviewChart.balance(id)
        return HStack(spacing: 12) {
            logo(id.brand)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plan?.ledger.valid?.plan ?? id.title).fontWeight(.semibold)
                    if status {
                        Label(L10n.text("已接入", "Connected"), systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                Text(planHint(id, action: action)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if charts.contains(balance) || (id == .codex && charts.contains(.accountWeek)) {
                    HStack(spacing: 14) {
                        if charts.contains(balance) {
                            chartToggle(balance, title: L10n.text("剩余进度条", "Remaining bar"))
                        }
                        if id == .codex && charts.contains(.accountWeek) {
                            chartToggle(.accountWeek, title: L10n.text("账户近 7 日", "Account · 7 days"))
                        }
                    }.disabled(!machine.prefs.display.sections.contains(.plans))
                }
            }
            Spacer(minLength: 0)
            Button(action.title) { machine.connectOrRecover(id) }
                .accessibilityLabel(id.title + " · " + action.title)
                .disabled(action.isBusy)
            planOptions(id, connected: connected)
                .disabled(id == .antigravity && machine.antigravitySetup != nil)
        }
    }

    private func planHint(_ id: PlanID, action: PlanAction) -> String {
        let plan = machine.plans[id]
        if plan?.provider.origin == .file {
            return L10n.text("当前是导入快照，接入后将替换快照", "Connecting replaces this imported snapshot.")
        }
        switch action {
        case .missingCodex: return L10n.text("需安装并登录 Codex", "Install and sign in to Codex")
        case .guide where ProcessInfo.processInfo.environment["AGY_CLI_PATH"] != nil:
            return L10n.text("请修正 AGY_CLI_PATH 路径", "Check the AGY_CLI_PATH override")
        case .install, .guide:
            return L10n.text("需安装 Google 官方工具 agy", "Requires Google’s agy client")
        case .login:
            return L10n.text("未读到额度，请检查 Google 登录", "Could not read limits. Check your Google sign-in.")
        case .key:
            return plan == nil
                ? L10n.text("使用 AI Gateway 密钥，仅本次有效", "AI Gateway key · This session only")
                : L10n.text("请重新输入 AI Gateway 密钥", "Re-enter your AI Gateway key")
        default: break
        }
        if let failure = plan?.failure {
            if id == .codex && failure == .authentication {
                return L10n.text("请在 Codex 登录 ChatGPT 后重试", "Sign in to ChatGPT in Codex and retry")
            }
            return failure.message
        }
        switch id {
        case .codex: return L10n.text("使用 Codex 的登录状态", "Uses your Codex sign-in")
        case .antigravity: return L10n.text("通过 agy 读取 · 手动刷新", "Via agy · Manual refresh")
        case .vercel: return L10n.text("AI Gateway · 团队共享额度", "AI Gateway · Shared team allowance")
        }
    }

    private func planOptions(_ id: PlanID, connected: Bool) -> some View {
        optionsMenu(id.title) {
            if machine.plans[id]?.ledger.valid != nil {
                Button(L10n.text("查看额度明细", "Show plan details")) {
                    machine.settingsWindow?.close()
                    machine.viewPlan(id)
                }
                Divider()
            }
            if id == .antigravity {
                if let client = PlanTransport.antigravityClient {
                    if machine.plans[id]?.failure == .authentication {
                        Button(L10n.text("重新读取额度", "Retry reading limits")) { machine.retryQuota(id) }
                    } else {
                        Button(L10n.text("用 Google 登录…", "Sign in with Google…")) {
                            machine.startSetup(.login(client))
                        }
                    }
                }
                Button(L10n.text("安装和登录指南…", "Setup guide…")) { machine.showAntigravityGuide() }
            }
            if id == .vercel && connected {
                Button(L10n.text("更换密钥…", "Change key…")) { machine.promptForGatewayKey() }
            }
            Button(L10n.text("导入额度 JSON…", "Import quota JSON…")) { machine.importPlan(id) }
            if machine.plans[id] != nil {
                Divider()
                Button(
                    connected ? L10n.text("断开接入", "Disconnect") : L10n.text("移除快照", "Remove snapshot"),
                    role: .destructive
                ) { machine.removePlan(id) }
            }
        }
    }

    private func agentSettings(_ sources: OverviewSources) -> some View {
        let grouping = machine.prefs.display.grouping
        let charts = sources.charts(for: .agents, grouping: grouping)
        let sections = machine.prefs.display.sections
        let modelsAvailable = sources.sections.contains(.models)
        return VStack(alignment: .leading, spacing: 8) {
            Text(OverviewSection.agentAndModels).font(.headline)
            Text(
                L10n.text(
                    "开启后，从这台 Mac 的会话记录统计今日 Token。数据仅在本机处理。",
                    "Choose apps to count today’s tokens from session logs on this Mac. Data stays on this Mac."
                )
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(LocalAgent.allCases, id: \.self) { agent in
                        if agent != LocalAgent.allCases.first { Divider() }
                        agentRow(agent, hourly: charts.contains(.hours(agent)))
                    }
                    if machine.hasAgents {
                        Divider()
                        HStack(spacing: 16) {
                            Toggle(
                                L10n.text("显示 Agent 小计", "Print agent totals"), isOn: model.section(.agents))
                            Toggle(L10n.text("按模型展开", "Model breakdown"), isOn: model.section(.models))
                                .disabled(!modelsAvailable && !sections.contains(.models))
                            if charts.contains(.agentShare) {
                                chartToggle(.agentShare, title: L10n.text("用量占比", "Agent share"))
                                    .disabled(!sections.contains(.agents))
                            }
                        }.toggleStyle(.checkbox)
                        if !modelsAvailable {
                            Text(
                                L10n.text(
                                    "会话中有模型记录时可显示明细",
                                    "Model details require session records with model names.")
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        } else if sections.contains(.models) {
                            Picker(L10n.text("明细分组", "Group details"), selection: model.display(\.grouping)) {
                                ForEach(AgentGrouping.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.pickerStyle(.segmented)
                            HStack(spacing: 14) {
                                ForEach(sources.charts(for: .models, grouping: grouping), id: \.self) {
                                    chart in
                                    chartToggle(chart, title: chart.title)
                                }
                            }
                        }
                    }
                }.padding(8)
            }
        }
    }

    private func agentRow(_ agent: LocalAgent, hourly: Bool) -> some View {
        let name = agent == .dsh ? "DeepSeek Harness (dsh)" : agent.title
        let active = machine.prefs.agents.contains(agent)
        let issue = machine.localActivity?.issues[agent]
        let custom = machine.prefs.agentFolders[agent.rawValue]
        return HStack(spacing: 12) {
            logo(agent.brand)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).fontWeight(.semibold)
                if let issue {
                    Text(issue.title).foregroundStyle(.secondary).font(.callout)
                } else if active && machine.localActivity == nil {
                    Text(L10n.text("读取中…", "Reading…")).font(.callout).foregroundStyle(.secondary)
                }
                if hourly {
                    chartToggle(.hours(agent), title: L10n.text("今日每小时", "Hourly today"))
                        .disabled(!machine.prefs.display.sections.contains(.agents))
                }
            }
            Spacer(minLength: 0)
            if issue == .missingDirectory {
                Button(L10n.text("选择目录…", "Choose folder…")) { machine.chooseSessions(agent) }
            }
            Toggle(name, isOn: model.agent(agent)).labelsHidden().toggleStyle(.switch)
            optionsMenu(name) {
                Button(L10n.text("选择会话目录…", "Choose session folder…")) { machine.chooseSessions(agent) }
                if custom != nil {
                    Button(L10n.text("恢复默认目录", "Reset folder")) { machine.resetSessions(agent) }
                }
            }
            .help((custom ?? agent.sessions).path)
        }
    }

    private func chartToggle(_ chart: OverviewChart, title: String) -> some View {
        Toggle(title, isOn: model.chart(chart)).toggleStyle(.checkbox)
            .accessibilityLabel(chart.title)
    }

    private func optionsMenu<Items: View>(_ name: String, @ViewBuilder items: () -> Items) -> some View {
        Menu(content: items) { Image(systemName: "ellipsis.circle").font(.title3) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(name + L10n.text(" · 更多选项", " · More options"))
    }

    private func logo(_ brand: Brand) -> some View {
        Group {
            if let glyph = brand.glyph {
                Image(decorative: glyph, scale: 1).renderingMode(.template).resizable()
            } else {
                Image(systemName: "square.dashed")
            }
        }.frame(width: 24, height: 24).foregroundStyle(.primary).accessibilityHidden(true)
    }
}

extension ReceiptSettings {
    func agent(_ agent: LocalAgent) -> Binding<Bool> {
        Binding(
            get: { self.machine.prefs.agents.contains(agent) },
            set: { enabled in
                if self.machine.prefs.agents.contains(agent) != enabled { self.machine.toggleAgent(agent) }
            })
    }
}
