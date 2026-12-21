import AppKit
import ReceiptCore

@MainActor func planProof(_ path: String) async {
    do {
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let heads: [Skin] = [.ivory, .metal, .sea]
        let board = Bitmap(390 * Double(PlanID.allCases.count), 716, 2)
        for (index, id) in PlanID.allCases.enumerated() {
            let source = PlanProvider.sample(id)
            let snapshot = try await source.snapshot(Query(source.scope, golden))
            let paper = Paper(.daily(snapshot, .golden), Item.normal, .warm, 42)
            let image = preview(paper, Head(skin: heads[index % heads.count]))
            board.draw { $0.image(image, boxRect(Double(index) * 390, 8, 390, paper.height + 96)) }
            try png(image)?.write(to: directory.appendingPathComponent(id.rawValue + ".png"))
        }
        try png(board.image)?.write(to: directory.appendingPathComponent("Plans.png"))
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
            try check(!makeMenu().items.contains { $0.identifier?.rawValue == "startMeter" }, "真实额度不显示模拟打表")
            let old = L10n.language
            applyLanguage(.english)
            try check(scene.paper?.summary.contains("Demo data") == true, "英文演示标记")
            applyLanguage(.simplifiedChinese)
            try check(scene.paper?.summary.contains("演示数据") == true, "中文演示标记")
            applyLanguage(old)
            hide()
        }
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
        selectPlan(PlanProvider(.codex) { _ in throw PlanError.authentication })
        try await waitForPlan()
        try check(latest == nil && daily == nil && scene.paper?.body.printable == false, "读取失败后隔离旧票")
        selectPlan(
            PlanProvider(.vercel) { _ in
                try await Task.sleep(nanoseconds: 200_000_000)
                throw PlanError.invalid
            })
        try await pause(0.03)
        hide()
        selectPlan(.sample(.codex))
        try await waitForPlan()
        try await pause(0.3)
        try check(latest?.scope.providerID == "codex" && planFailure == nil, "丢弃旧连接的迟到响应")
        hide()
        change(.standard)
        try check(!hasPlan && daily == nil && scene.paper == nil, "切回模拟账本立即清除隐藏订阅")
        hide()
    }
}
