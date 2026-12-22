import AppKit
import ReceiptCore

extension Machine {
    /// Exercise the same launch mode as a new installation. This process owns
    /// an isolated defaults suite and pasteboard. No real accounts are queried.
    func exerciseOnboarding() async throws {
        forceReduced = true
        let board = (exporter.board as! Paste).board
        let original = board.changeCount
        let lang = L10n.language
        applyLanguage(.simplifiedChinese)
        show()
        guard case .welcome = scene.paper?.body, let paper = scene.paper else {
            throw CheckFailed.mismatch("新安装应显示接入引导")
        }
        try check(
            needsSetup && !paper.body.printable && !scene.enabled(.flag) && scene.head.main == .connect
                && status.button?.title == "" && daily == nil, "冷启无模拟余额、导出或打表")
        try check(
            paper.tips.compactMap(\.action) == PlanID.allCases.map(PaperAction.connect) + [.main],
            "订阅可直接点选，会话统计先进入设置")
        for tip in paper.tips {
            let box = paper.surface.projected(tip.box, slot: scene.head.slot)
            let tap = scene.paperAction(at: pt(box.midX, box.midY))
            try check(tap == tip.action, tip.label + " · 纸面投影与点击一致")
        }
        let legacy = try JSONDecoder().decode(Preferences.self, from: Data(#"{"auto":false}"#.utf8))
        try check(
            !legacy.auto && !legacy.installWhenIdle && Preferences().auto && !Preferences().installWhenIdle,
            "保留禁用更新的旧偏好，新安装默认每日检查并等待点击")
        try check(scene.updateButton.isHidden && !canUpdate && scene.bounds.minY == 0, "无更新时保留原有打印机和热区")
        try await checkSettingsWindow()
        applyLanguage(.english)
        try check(
            scene.paper?.summary.contains("Your first receipt") == true && title(.main) == "Connect",
            "英文引导和橙键同步")
        applyLanguage(lang)
        wake()
        refresh(.poll)
        startMeter()
        try check(ride == nil && demoLedger.lastAttempt == nil && !fetching, "空状态唤醒和刷新不会加载演示")
        hide()
        try checkPlanMigration()
        show()

        let codex = PlanProvider(
            .codex, origin: .live,
            report: { _ in
                let quota = Data(
                    #"{"rateLimits":{"primary":{"usedPercent":76,"windowDurationMins":300}}}"#.utf8)
                let week = Data(
                    #"{"result":{"dailyUsageBuckets":[{"startDate":"2026-12-22","tokens":7123}]}}"#.utf8)
                return (quota, week)
            })
        selectPlan(codex)
        try check(scene.head.main == .loading && !scene.enabled(.main), "首个来源读取期间不重复接入")
        await plans[.codex]?.task?.value
        let first = plans[.codex]?.ledger.valid
        try check(first?.accountActivity?.days.count == 7 && first?.tokens == nil, "账户统计独立于本机用量")
        let manual = groupedPlanFixture(origin: .live)
        let now = Date()
        let initial = try await manual.snapshot(Query(manual.scope, now))
        let later = try await manual.snapshot(Query(manual.scope, now.addingTimeInterval(3)))
        try check(initial.windows.map(\.resetsAt) == later.windows.map(\.resetsAt), "模拟打表跨秒保持额度重置时间")
        selectPlan(manual)
        await plans[.antigravity]?.task?.value
        selectPlan(PlanProvider(.vercel) { _ in throw PlanError.authentication })
        await plans[.vercel]?.task?.value
        guard case .overview(let combined) = scene.paper?.body else {
            throw CheckFailed.mismatch("未显示合票")
        }
        try check(
            combined.rows.map(\.id) == PlanID.allCases && combined.rows[0].snapshot == first
                && combined.rows[1].snapshot != nil && combined.rows[2].failure == .authentication
                && scene.paper?.tips.compactMap(\.action) == [.connect(.vercel)]
                && scene.paper?.body.printable == true,
            "密钥失效只影响一行，其他订阅仍能打印")
        try checkModelAllowances(combined)
        try check(combined.activity == nil && combined.local == nil && agentReader == nil, "默认不读本机日志，不展示趋势图")
        let supported = overviewSources.charts(for: .plans, grouping: .agent)
        try check(
            supported == [.balance(.codex), .accountWeek, .balance(.antigravity)],
            "额度读数只提供有数据的进度条和账户历史")
        key(.settings)
        guard let settings = settingsWindow?.model else { throw CheckFailed.mismatch("无法打开数据与图表") }
        try await renderSettings("Connected")
        settings.chart(.accountWeek).wrappedValue = true
        try check(scene.paper?.summary.contains("7123 Token") == true, "勾选后才显示 Codex 账户七日统计")
        settings.chart(.accountWeek).wrappedValue = false
        settings.chart(.balance(.antigravity)).wrappedValue = false
        guard case .overview(let compact) = scene.paper?.body else { throw CheckFailed.mismatch("订阅额度") }
        try check(
            compact.rows[1].height < combined.rows[1].height
                && compact.rows[0].height == combined.rows[0].height
                && scene.paper?.summary.contains("Claude and GPT") == true,
            "按订阅单独关闭进度条，仍保留模型组数值")
        settings.chart(.balance(.antigravity)).wrappedValue = true
        settingsWindow?.close()
        let manualRead = plans[.antigravity]?.ledger.lastAttempt
        retryQuota(.vercel)
        await plans[.vercel]?.task?.value
        try check(
            plans[.codex]?.ledger.valid == first && plans[.antigravity]?.ledger.lastAttempt == manualRead,
            "单独重试保留其他来源的读取时间")
        viewPlan(.codex)
        try check(!showingOverview && latest == first && !fetching, "切换单项明细直接使用当前读数")
        viewOverview()
        try check(showingOverview && plans[.antigravity]?.task == nil, "回到合票不自动调用 agy")
        try check(
            scene.enabled(.flag) && makeMenu().items.contains { $0.identifier?.rawValue == "startMeter" },
            "真实订阅的黄牌和菜单可以打表")
        key(.flag)
        await meterReads.origin?.value
        try check(
            running && planStart?.count == 2 && scene.head.dial?.planLabel != nil && !canSelectPlan,
            "有效订阅读取起点，缺密钥的来源不阻塞")
        let opened = plans[.antigravity]?.ledger.lastAttempt
        key(.display)
        rename("Release")
        meterTick()
        try check(
            scene.enabled(.finish) && plans[.antigravity]?.ledger.lastAttempt == opened,
            "展开抽屉和计时不轮询 agy")
        key(.finish)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while finishing && ContinuousClock.now < deadline { try await pause(0.02) }
        guard case .taxi(let trip) = scene.paper?.body, let changes = trip.planChanges,
            changes.map(\.plan) == [.codex, .antigravity, .antigravity, .antigravity, .vercel]
        else {
            throw CheckFailed.mismatch("真实订阅行程票未打印")
        }
        guard
            changes.dropLast().allSatisfy({
                if case .remaining = $0.reading { return true }
                return false
            }),
            changes.compactMap({ $0.modelWindow?.modelGroup?.shortName }) == [
                "Gemini", "Gemini", "Claude / GPT",
            ]
        else {
            throw CheckFailed.mismatch("起止额度未对齐")
        }
        try check(
            trip.name == "Release" && trip.total == nil && changes.last?.reading == .missingStart
                && scene.paper?.summary.contains("Demo Plan") == false && !running && !finishing
                && planStart == nil && scene.head.main == .back,
            "自动结单并清除起点，票面保留真实可用读数")
        let printed = scene.paper?.id
        pollPlan()
        settled()
        try check(scene.paper?.id == printed, "后台刷新不会覆盖行程票")
        key(.main)
        guard case .overview = scene.paper?.body else { throw CheckFailed.mismatch("行程返回合票") }
        try await checkRestoredMeter()
        scene.completeTear()
        pollPlan()
        try check(scene.paper == nil && scene.state == .torn, "刷新不自动补打已撕掉的合票")
        key(.main)
        try check(scene.paper?.body.printable == true && !fetching, "补打合票不联网")
        removePlan(.codex)
        removePlan(.antigravity)
        try check(
            scene.paper?.body.printable == false && daily == nil && scene.head.main == .retry,
            "唯一来源异常时按橙键可直接恢复，不打印空票")
        removePlan(.vercel)
        selectPlan(codex)
        let pending = plans[.codex]?.task
        removePlan(.codex)
        await pending?.value
        let saved: [String]? = recall("planSources")
        try check(
            needsSetup && scene.head.main == .connect && daily == nil && latest == nil && saved == [],
            "清空来源回到引导，延迟读取不会恢复旧票")
        try await checkLocalAgents(with: codex)
        try check(board.changeCount == original, "引导与接入不写剪贴板")
        hide()
    }

    /// Render the isolated form from its own view tree, without reading the desktop.
    private func renderSettings(_ name: String) async throws {
        guard let path = argument("--settings-proofs"), let view = settingsWindow?.contentView else { return }
        try await pause(0.14)
        view.layoutSubtreeIfNeeded()
        let rect = view.bounds
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: rect) else {
            throw CheckFailed.mismatch("无法绘制设置窗口")
        }
        view.cacheDisplay(in: rect, to: bitmap)
        guard let layer = bitmap.cgImage else { throw CheckFailed.mismatch("无法编码设置校样") }
        let sheet = Bitmap(Double(layer.width), Double(layer.height))
        let area = boxRect(0, 0, Double(layer.width), Double(layer.height))
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            sheet.c.setFillColor(NSColor.windowBackgroundColor.cgColor)
            sheet.c.fill(area)
        }
        Pen(sheet.c).image(layer, area)
        guard let data = png(sheet.image) else { throw CheckFailed.mismatch("无法编码设置校样") }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name + ".png"))
    }

    private func checkSettingsWindow() async throws {
        let items = makeMenu().items
        try check(
            items.filter { $0.title == "小票设置…" && $0.isEnabled }.count == 1
                && !items.contains { $0.hasSubmenu }, "右键只保留一个设置入口")
        try check(PlanID.codex.title == "ChatGPT" && LocalAgent.codex.title == "Codex", "订阅和工具分别命名")
        let agy = URL(fileURLWithPath: "/test/agy")
        let brew = URL(fileURLWithPath: "/test/brew")
        try check(
            PlanAction.antigravity(client: nil, installer: nil, connected: false, failure: nil) == .guide
                && PlanAction.antigravity(client: nil, installer: brew, connected: false, failure: nil)
                    == .install(brew)
                && PlanAction.antigravity(client: agy, installer: brew, connected: false, failure: nil)
                    == .connect
                && PlanAction.antigravity(
                    client: agy, installer: nil, connected: true, failure: .authentication) == .login(agy)
                && PlanAction.antigravity(client: agy, installer: nil, connected: true, failure: nil)
                    == .refresh,
            "Antigravity 只提供一个合适的主操作")
        try check(
            Brand.allCases.allSatisfy { $0.glyph != nil } && Brand.model("private/unknown") == nil,
            "各标志离线可用，未知模型不猜品牌")
        key(.main)
        try await pause(0.12)
        guard let window = settingsWindow, window.isVisible, window.title == "小票设置" else {
            throw CheckFailed.mismatch("橙键打开设置")
        }
        try await renderSettings("Welcome")
        for page in ReceiptSettings.Page.allCases {
            window.model.page = page
            try await pause(0.05)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        key(.settings)
        try check(
            settingsWindow === window && window.model.page == .data && agentReader == nil && !fetching,
            "齿轮复用接入窗口，浏览设置不读取账户或日志")
        applyLanguage(.english)
        try check(window.title == "Receipt Settings", "语言联动设置窗口")
        try await renderSettings("English")
        window.performClose(nil)
        try check(settingsWindow == nil && panel.level == .popUpMenu, "关闭设置恢复小票窗口层级")
    }

    private func checkLocalAgents(with codex: PlanProvider) async throws {
        let directory = temporary.appendingPathComponent("dsh")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        openSettings()
        guard let settings = settingsWindow?.model else { throw CheckFailed.mismatch("无法设置 Agent") }
        settings.agent(.dsh).wrappedValue = true
        await agentTask?.value
        try check(
            scene.head.main == .refresh && scene.paper?.body.printable == false
                && localActivity?.issues[.dsh] == .noUsage,
            "空会话目录是已开启，提示等待用量，橙键可刷新")
        let ms = Int(Date().timeIntervalSince1970 * 1000)
        let line = """
            {"type":"assistant/message","time":\(ms),"seq":1,"data":{"message":{"source":{"model":"deepseek/v4","provider":"vercel-ai-gateway"}},"usage":{"totalTokens":4567}}}
            """
        try Data(line.utf8).write(to: directory.appendingPathComponent("session.v4.jsonl"))
        key(.main)
        await agentTask?.value
        try check(
            !needsSetup && !canMeter && !hasPlan && showingOverview && scene.paper?.body.printable == true
                && localActivity?.tokens == 4567
                && scene.paper?.summary.contains("Vercel AI Gateway") == false,
            "只接入 dsh 可以独立打印，不创建虚拟套餐或打表")
        try check(
            overviewSources.charts(for: .agents, grouping: .agent) == [.hours(.dsh)]
                && overviewSources.sections == [.agents, .models]
                && !settings.chart(.hours(.dsh)).wrappedValue
                && !settings.section(.models).wrappedValue, "会话单来源默认只显示今日小计，隐藏不支持的图表")
        settings.chart(.hours(.dsh)).wrappedValue = true
        settings.section(.models).wrappedValue = true
        try check(
            scene.paper?.summary.contains("Agent 与模型") == true
                && scene.paper?.summary.contains("deepseek/v4") == true, "同一 Agent 的模型明细内嵌于会话用量")
        settings.display(\.grouping).wrappedValue = .provider
        try check(
            scene.paper?.summary.contains("每小时 Token") == true
                && scene.paper?.summary.contains("Vercel AI Gateway") == true && agentTask == nil,
            "切换分组和图表只重新排版")
        settings.section(.agents).wrappedValue = false
        try check(
            scene.paper?.summary.contains("每小时 Token") == false
                && scene.paper?.summary.contains("deepseek/v4") == true, "明细可独立显示，隐藏小计不重复计量")
        settings.chart(.modelHours).wrappedValue = true
        try check(scene.paper?.summary.contains("每小时 Token") == true, "模型小时图有独立开关")
        settings.section(.agents).wrappedValue = true
        settingsWindow?.close()
        try await checkCombinedSettings(with: codex)
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        try check(
            restored.agents == [.dsh] && restored.display.grouping == .provider
                && restored.display.charts.contains(.hours(.dsh)),
            "恢复本机接入和展示偏好")
        toggleAgent(.codex)
        await agentTask?.value
        try check(
            localActivity?.issues[.codex] == .missingDirectory && localActivity?.tokens == 4567,
            "本机多选时，一个目录不可用不影响已有数据")
        toggleAgent(.dsh)
        await agentTask?.value
        try check(
            scene.head.main == .settings && scene.paper?.summary.contains("检查会话目录") == true,
            "目录缺失有设置入口，与当天无用量区分")
        toggleAgent(.dsh)
        let cancelled = agentTask
        toggleAgent(.codex)
        toggleAgent(.dsh)
        await cancelled?.value
        try check(
            needsSetup && agentReader == nil && localActivity == nil && scene.head.main == .connect,
            "移除后清空缓存并忽略延迟结果")
    }

    private func checkCombinedSettings(with codex: PlanProvider) async throws {
        selectPlan(groupedPlanFixture(origin: .live))
        await plans[.antigravity]?.task?.value
        selectPlan(codex)
        await plans[.codex]?.task?.value
        let stamp = plans[.antigravity]?.ledger.lastAttempt
        key(.settings)
        guard let settings = settingsWindow?.model, let receipt = scene.paper,
            case .overview(let combined) = receipt.body
        else { throw CheckFailed.mismatch("合票设置不可用") }
        try check(
            combined.local != nil && combined.rows.count == 2
                && receipt.summary.contains("订阅额度") && receipt.summary.contains("Agent 与模型")
                && receipt.tips.allSatisfy {
                    $0.box.maxY <= combined.agentsY
                        || $0.box.minY >= combined.agentsY + PlanOverview.headingHeight
                },
            "订阅与会话分区，图表和模型热区避开分界")
        try await renderSettings("Combined")
        settings.section(.plans).wrappedValue = false
        try check(
            scene.paper?.summary.contains("ChatGPT") == false
                && scene.paper?.summary.contains("deepseek/v4") == true
                && plans[.antigravity]?.ledger.lastAttempt == stamp,
            "隐藏订阅保留会话和手动刷新状态")
        settings.section(.models).wrappedValue = false
        settings.section(.agents).wrappedValue = false
        try check(
            scene.head.main == .settings && scene.paper?.body.printable == false && daily == nil,
            "隐藏所有栏目后只提供设置入口，不会打印其他数据")
        settings.section(.plans).wrappedValue = true
        settings.section(.agents).wrappedValue = true
        settings.section(.models).wrappedValue = true
        settingsWindow?.close()
        removePlan(.codex)
        removePlan(.antigravity)
    }

    private func checkModelAllowances(_ overview: PlanOverview) throws {
        let row = overview.rows[1]
        guard let snapshot = row.snapshot, let paper = scene.paper else {
            throw CheckFailed.mismatch("缺少模型组")
        }
        let labels = paper.tips.map(\.label)
        try check(
            snapshot.windows.count == 3
                && snapshot.windows.allSatisfy { window in
                    labels.contains { $0.contains(window.title) && $0.contains(window.left) }
                } && snapshot.planStatus.contains("Claude / GPT"), "合票分别列出两组的三个有效窗口和正确的菜单栏归属")

        var details = OverviewDisplay()
        details.sections = [.models]
        let gone = OverviewSources(rows: overview.rows, agents: [.dsh], activity: nil).receipt(details)
        let empty = Paper(.overview(gone))
        try check(
            !gone.hasReadings && !gone.waitingForFirstReading && !empty.body.printable
                && !empty.summary.contains("ChatGPT") && !empty.summary.contains("Antigravity"),
            "模型数据消失后不自动显示或导出已隐藏的订阅")
        let retry = PlanOverview.Row(
            id: .antigravity, snapshot: snapshot, failure: .timedOut, fetching: false)
        let fallback = Paper(.overview(PlanOverview(rows: [retry, overview.rows[2]])))
        let actions = fallback.tips.filter { $0.action != nil }
        try check(
            actions.compactMap(\.action) == [.connect(.antigravity), .connect(.vercel)]
                && actions[0].box.maxY < actions[1].box.minY
                && actions[1].box.maxY < fallback.height,
            "模型组增加行高后，重试区域与下一订阅不重叠")
    }

    private func checkRestoredMeter() async throws {
        viewPlan(.codex)
        key(.flag)
        await meterReads.origin?.value
        rename("Restored trip")
        savePlanTimer()
        let data = prefsStore.data(forKey: "planTimer") ?? Data()
        let stored = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        try check(Set(stored?.keys.map { $0 } ?? []) == ["start", "name"], "恢复记录不保存账户余额")
        let manualRead = plans[.antigravity]?.ledger.lastAttempt
        meterReads.reset()
        ride = nil
        planStart = nil
        restorePlanMeter()
        try check(
            running && planStart?.isEmpty == true && ride?.name == "Restored trip",
            "重启后恢复计时和名称")
        finishMeter()
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while finishing && ContinuousClock.now < deadline { try await pause(0.02) }
        try check(
            lastTrip?.planChanges?.allSatisfy { $0.reading == .missingStart } == true
                && plans[.antigravity]?.ledger.lastAttempt == manualRead,
            "恢复行程只计时，不把新登录的账户当起点")
        scene.completeTear()
        guard case .daily(let snapshot, _) = scene.paper?.body, snapshot.scope.providerID == "codex" else {
            throw CheckFailed.mismatch("撕下行程票应回到原订阅明细")
        }
        savePlanTimer()
        viewOverview()
    }

    private func checkPlanMigration() throws {
        let old = MeterRecovery(
            version: 1, ride: Ride(Scope(), golden, [.today]),
            clock: MockClock(golden), threshold: nil, scenario: .standard)
        remember(old, "meter")
        remember("codex", "planSource")
        boot()
        restorePlans()
        let saved: [String]? = recall("planSources")
        try check(
            ride == nil && prefsStore.data(forKey: "meter") == nil && saved == ["codex"]
                && prefsStore.data(forKey: "planSource") == nil, "旧模拟行程不阻塞单来源迁移")
        plans.clear()
        remember(["antigravity", "codex", "unsupported"], "planSources")
        restorePlans()
        try check(
            plans.restorable == ["antigravity", "codex"] && plans.active?.manual == true && !fetching,
            "恢复多来源顺序，忽略未知项且不自动启动登录")
        plans.clear()
        rememberPlans()
    }
}
