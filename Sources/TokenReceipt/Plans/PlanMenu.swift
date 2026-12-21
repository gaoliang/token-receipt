import AppKit
import ReceiptCore
import UniformTypeIdentifiers

extension Machine {
    func sourceMenu(_ menu: NSMenu) {
        let current = ledger.source
        let title = current?.plan.title ?? L10n.text("模拟账本", "Demo ledger")
        let canChange = ride == nil && !finishing && !exporter.busy
        menu.group(L10n.text("订阅与套餐 · ", "Plans · ") + title, "rectangle.stack") { group in
            if let current { group.item(current.origin.title + " · " + current.plan.title) }
            if !canChange { group.item(L10n.text("请先完成当前行程或导出", "Finish metering or exporting first")) }
            if !self.demo && !self.testing {
                for plan in PlanID.allCases {
                    if plan == .antigravity {
                        group.group(plan.title) { self.antigravityMenu($0, enabled: canChange) }
                        continue
                    }
                    group.item(
                        plan.title + (plan == .vercel ? "…" : ""),
                        on: current?.plan == plan && current?.origin == .live, enabled: canChange
                    ) {
                        self.connect(plan)
                    }
                }
                group.divide()
            }
            group.item(L10n.text("模拟账本", "Demo ledger"), on: current == nil, enabled: canChange) {
                self.change(.standard)
            }
            group.group(L10n.text("试用样例", "Try sample data")) { sub in
                for plan in PlanID.allCases {
                    sub.item(
                        plan.title, on: current?.plan == plan && current?.origin == .sample,
                        enabled: canChange
                    ) {
                        self.selectPlan(.sample(plan))
                    }
                }
            }
            group.group(L10n.text("导入额度 JSON", "Import quota JSON")) { sub in
                for plan in PlanID.allCases {
                    sub.item(plan.title + "…", enabled: canChange) { self.importPlan(plan) }
                }
            }
        }
    }

    private func connect(_ id: PlanID) {
        if id != .vercel {
            selectPlan(PlanTransport.provider(id))
            return
        }
        if let gatewayKey, !gatewayKey.isEmpty {
            selectPlan(PlanTransport.provider(.vercel, key: gatewayKey))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = PlanID.vercel.title
        prompt.informativeText = L10n.text(
            "输入 AI Gateway 密钥，仅用于本次运行读取额度。不会保存或调用模型。",
            "Enter an AI Gateway key for this session. Only the credit balance endpoint is queried. The key is never saved."
        )
        prompt.addButton(withTitle: L10n.text("连接", "Connect"))
        prompt.addButton(withTitle: L10n.text("取消", "Cancel")).keyEquivalent = "\u{1b}"
        let field = NSSecureTextField(frame: boxRect(0, 0, 280, 25))
        field.placeholderString = "AI_GATEWAY_API_KEY"
        defer { field.stringValue = "" }
        guard modal(prompt, field) == .alertFirstButtonReturn else { return }
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { selectPlan(PlanTransport.provider(id, key: key)) }
    }

    private func importPlan(_ id: PlanID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = L10n.text(
            "选择 \(id.title) 额度数据，请勿选择登录凭据。", "Choose \(id.title) usage data. Do not select credentials.")
        if id != .vercel {
            panel.message += L10n.text(" 支持 CodexBar 导出的 JSON。", " CodexBar JSON is supported.")
        }
        panel.level = .floating
        guard withModal({ panel.runModal() }) == .OK, let url = panel.url else { return }
        let generation = ledger.generation
        Task {
            do {
                let source = try await Self.readSnapshot(id, url)
                guard generation == ledger.generation else { return }
                selectPlan(source)
            } catch {
                guard generation == ledger.generation else { return }
                alert(L10n.text("无法导入", "Import failed"), (error as? PlanError ?? .invalid).message)
            }
        }
    }

    nonisolated private static func readSnapshot(_ id: PlanID, _ url: URL) async throws -> PlanProvider {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw PlanError.invalid
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: PlanProvider.byteLimit + 1),
            data.count <= PlanProvider.byteLimit
        else { throw PlanError.invalid }
        return try PlanProvider(importing: id, data: data)
    }

    func planDisplayMenu(_ menu: NSMenu) {
        menu.item(
            L10n.text("菜单栏显示剩余额度", "Show allowance in menu bar"), "menubar.rectangle", on: prefs.mode != .icon
        ) {
            self.prefs.mode = self.prefs.mode == .icon ? .today : .icon
            self.updateStatus()
        }
        menu.item(Item.footer.title, "barcode", on: prefs.items.contains(.footer)) {
            if self.prefs.items.contains(.footer) {
                self.prefs.items.remove(.footer)
            } else {
                self.prefs.items.insert(.footer)
            }
            self.redrawPaper()
        }
    }

    func planAlerts(_ menu: NSMenu) {
        guard ledger.source?.origin == .live, !manualQuota else { return }
        menu.group(L10n.text("低额度提醒", "Low quota alert"), "bell") { sub in
            sub.item(L10n.text("仅适用于有比例的窗口", "Only for windows with a known percentage"))
            for level in [0, 5, 10, 20, 25] {
                let title = level == 0 ? L10n.text("关闭", "Off") : L10n.text("剩余 \(level)%", "\(level)% left")
                sub.item(title, on: self.prefs.lowQuota == level) { self.prefs.lowQuota = level }
            }
        }
    }

    func languageMenu(_ menu: NSMenu) {
        menu.group(L10n.text("语言", "Language"), "globe") { sub in
            for language in Language.allCases {
                sub.item(language.title, on: L10n.language == language) { self.applyLanguage(language) }
            }
        }
    }

    func applyLanguage(_ language: Language) {
        L10n.language = language
        remember(language.rawValue, "language")
        if case .error = scene.paper?.body {
            if hasPlan { scene.load(planErrorPaper(), feed: false) } else { presentFault() }
        } else {
            redrawPaper()
        }
        syncMeter()
    }
}
