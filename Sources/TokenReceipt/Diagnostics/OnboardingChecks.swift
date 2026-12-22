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
        try check(paper.tips.compactMap(\.connect) == PlanID.allCases, "三种来源均可直接点选")
        for tip in paper.tips {
            let box = paper.surface.projected(tip.box, slot: scene.head.slot)
            let tap = scene.paperAction(at: pt(box.midX, box.midY))
            try check(tap == tip.connect.map(Scene.PaperAction.connect), tip.label + " · 纸面投影与点击一致")
        }
        let items = makeMenu().item(withTitle: "订阅与套餐")?.submenu?.items ?? []
        try check(
            items.contains { $0.title == "Codex" && $0.isEnabled }
                && !items.contains { $0.title.contains("模拟") || $0.title.contains("样例") }, "设置提供真实接入入口")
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
        let manual = PlanProvider(.antigravity) { _ in
            Data(
                #"{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_fraction":0.74}]}]}"#
                    .utf8)
        }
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
                && scene.paper?.tips.compactMap(\.connect) == [.vercel]
                && scene.paper?.body.printable == true,
            "密钥失效只影响一行，其他订阅仍能打印")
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
            changes.map(\.plan) == PlanID.allCases
        else {
            throw CheckFailed.mismatch("真实订阅行程票未打印")
        }
        guard case .remaining = changes[0].reading, case .remaining = changes[1].reading else {
            throw CheckFailed.mismatch("起止额度未对齐")
        }
        try check(
            trip.name == "Release" && trip.total == nil && changes[2].reading == .missingStart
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
        try check(board.changeCount == original, "引导与接入不写剪贴板")
        hide()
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
