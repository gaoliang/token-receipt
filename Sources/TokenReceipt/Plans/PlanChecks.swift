import AppKit
import ReceiptCore

@MainActor func planProof(_ path: String) async {
    do {
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let heads: [Skin] = [.ivory, .metal, .sea]
        let board = Bitmap(390 * Double(PlanID.allCases.count), 716, 2)
        var examples = [PlanOverview.Row]()
        for (index, id) in PlanID.allCases.enumerated() {
            let source = PlanProvider.sample(id)
            var snapshot = try await source.snapshot(Query(source.scope, golden))
            if id == .codex {
                let days = [394, 622, 260, 885, 417, 308, 536].enumerated().map {
                    ["startDate": "2026-12-\($0.offset + 16)", "tokens": $0.element * 1000] as [String: Any]
                }
                let data = try JSONSerialization.data(withJSONObject: ["result": ["dailyUsageBuckets": days]])
                snapshot.accountActivity = AccountActivity(codexReply: data)
            }
            examples.append(PlanOverview.Row(id: id, snapshot: snapshot, failure: nil, fetching: false))
            let paper = Paper(.daily(snapshot, .golden), Item.normal, .warm, 42)
            let image = preview(paper, Head(skin: heads[index % heads.count]))
            board.draw { $0.image(image, boxRect(Double(index) * 390, 8, 390, paper.height + 96)) }
            try png(image)?.write(to: directory.appendingPathComponent(id.rawValue + ".png"))
        }
        try png(board.image)?.write(to: directory.appendingPathComponent("Plans.png"))
        let start = Paper(.welcome(WelcomeReceipt(codexAvailable: true, agyAvailable: false)))
        let combined = Paper(.overview(PlanOverview(rows: examples)))
        let recovery = Paper(
            .overview(
                PlanOverview(rows: [
                    examples[0],
                    .init(id: .antigravity, snapshot: nil, failure: nil, fetching: false),
                    .init(id: .vercel, snapshot: nil, failure: .authentication, fetching: false),
                ])))
        let proofs = [
            ("Welcome", start, Head(main: .connect)), ("Overview", combined, Head(skin: .sea)),
            ("Reconnect", recovery, Head(skin: .metal)),
        ]
        let pair = Bitmap(754, combined.height + 112, 2)
        for (index, proof) in proofs.enumerated() {
            let image = preview(proof.1, proof.2)
            try png(image)?.write(to: directory.appendingPathComponent(proof.0 + ".png"))
            if index < 2 {
                pair.draw { $0.image(image, boxRect(Double(index) * 364, 8, 390, proof.1.height + 96)) }
            }
        }
        try png(pair.image)?.write(to: directory.appendingPathComponent("FirstRun.png"))
    } catch {
        print("Preview failed", error)
        exit(1)
    }
}

extension Machine {
    func exercisePlans() async throws {
        forceReduced = true
        func waitForPlan() async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while fetching && ContinuousClock.now < deadline { try await pause(0.02) }
            try check(!fetching, "读取订阅有界完成")
        }
        let legacy = try JSONDecoder().decode(
            Preferences.self,
            from: Data(
                #"{"skin":"海盐青","roll":"便利店白","destination":"复制图片","items":["今日合计"],"auto":false,"minutes":-2}"#
                    .utf8))
        try check(
            legacy.skin == .sea && legacy.roll == .white && legacy.destination == .copy
                && legacy.items == [.day] && !legacy.auto && legacy.minutes == 5, "旧偏好迁移和单项容错")
        for id in PlanID.allCases {
            selectPlan(.sample(id))
            try await waitForPlan()
            guard let paper = scene.paper, let value = latest else {
                throw CheckFailed.mismatch("Missing plan")
            }
            try check(
                value.scope.providerID == id.rawValue && paper.summary.contains(id.title)
                    && paper.tips.count == value.windows.count && status.button?.title == value.planStatus,
                id.title + " · 票面、热区与菜单栏一致")
            try check(!makeMenu().items.contains { $0.identifier?.rawValue == "startMeter" }, "静态样例不提供打表")
            let old = L10n.language
            applyLanguage(.english)
            try check(scene.paper?.summary.contains("Demo data") == true, "英文演示标记")
            applyLanguage(.simplifiedChinese)
            try check(scene.paper?.summary.contains("演示数据") == true, "中文演示标记")
            applyLanguage(old)
            hide()
        }
        let balances = plans.all.map(\.summary)
        let menu = makeMenu()
        try check(
            plans.all.map(\.id) == PlanID.allCases && plans.restorable.isEmpty
                && balances.allSatisfy { menu.item(withTitle: $0) != nil },
            "多个订阅同时显示，样例不写入偏好")
        let cached = plans[.codex]?.ledger.valid
        viewPlan(.codex)
        try check(
            !fetching && latest == cached && scene.paper?.summary.contains(PlanID.codex.title) == true,
            "切换订阅立即显示对应的缓存小票")
        hide()
        removePlan(.vercel)
        try check(plans.all.count == 2 && plans[.vercel] == nil && latest == cached, "移除后台订阅保留当前小票")
        removePlan(.codex)
        try check(plans.active?.id == .antigravity && latest == ledger.valid, "移除当前订阅切换至剩余来源")
        let cli = PlanProvider(.antigravity) { _ in
            Data(
                #"{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_fraction":0.74}]}]}"#
                    .utf8)
        }
        selectPlan(cli)
        try await waitForPlan()
        ledger.lastAttempt = .distantPast
        pollPlan()
        try check(!fetching && manualQuota && latest?.windows.count == 1, "Antigravity 手动刷新不触发后台轮询")
        hide()

        let entered = ledger.generation
        let prior = plans[.antigravity]
        selectPlan(.sample(.codex))
        try await waitForPlan()
        completePlanSetup(cli, replacing: prior, startedOn: entered)
        await plans[.antigravity]?.task?.value
        try check(
            plans.active?.id == .codex && plans[.antigravity] !== prior
                && plans[.antigravity]?.ledger.valid?.windows.count == 1, "登录期间切换小票，后台连接仍完成读取")
        hide()

        let quota = PlanProvider(.codex) { time in
            let used = time == golden ? 70 : 95
            return Data("{\"rateLimits\":{\"primary\":{\"usedPercent\":\(used)}}}".utf8)
        }
        var reminder = LowQuotaAlert()
        let before = try await quota.snapshot(Query(quota.scope, golden))
        let after = try await quota.snapshot(Query(quota.scope, golden.addingTimeInterval(1)))
        try check(
            reminder.observe(before, threshold: 10) == nil && reminder.observe(after, threshold: 10) != nil
                && reminder.observe(after, threshold: 10) == nil, "低额度提醒跨过阈值只报一次")
        let originalLevel = prefs.lowQuota
        prefs.lowQuota = 10
        selectPlan(quota)
        try await waitForPlan()
        viewPlan(.antigravity)
        hide()
        let background = plans[.codex]
        background?.pendingWarning = background?.ledger.valid?.windows.first
        deliverQuotaWarnings()
        try check(!visible && background?.pendingWarning != nil, "后台提醒保留至面板打开")
        show()
        try check(
            scene.message.contains(PlanID.codex.title) && background?.pendingWarning == nil
                && plans.active?.id == .antigravity, "提示后台来源且不改变当前小票")
        hide()
        prefs.lowQuota = originalLevel
        selectPlan(PlanProvider(.codex) { _ in throw PlanError.authentication })
        try await waitForPlan()
        try check(latest == nil && daily == nil && scene.paper?.body.printable == false, "读取失败后隔离旧票")
        selectPlan(
            PlanProvider(.vercel) { _ in
                try await Task.sleep(nanoseconds: 200_000_000)
                throw PlanError.invalid
            })
        try await pause(0.03)
        try check(
            plans.restorable.first == PlanID.vercel.rawValue
                && Set(plans.restorable) == Set(PlanID.allCases.map(\.rawValue)),
            "仅保存订阅标识，当前订阅排在首位")
        hide()
        selectPlan(.sample(.codex))
        try await waitForPlan()
        try await pause(0.3)
        try check(
            latest?.scope.providerID == "codex" && planFailure == nil && plans[.vercel]?.failure == .invalid,
            "后台订阅的迟到错误不会覆盖当前小票")
        hide()
        change(.standard)
        try check(!hasPlan && plans.all.isEmpty && daily == nil && scene.paper == nil, "切回模拟账本立即清除隐藏订阅")
        hide()
    }
}
