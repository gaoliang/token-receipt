import AppKit
import ReceiptCore
import UniformTypeIdentifiers

extension Machine {
    func sourceMenu(_ menu: NSMenu) {
        let title = L10n.text("订阅与套餐", "Plans")
        menu.group(title, "rectangle.stack") { self.populateSources($0) }
        if !demo && !plans.live.isEmpty {
            menu.item(
                L10n.text("全部订阅合票", "All subscriptions"), "list.bullet.rectangle",
                on: showingOverview, enabled: canSelectPlan
            ) { self.viewOverview() }
        }
        if plans.all.count > 1 || !plans.live.isEmpty {
            menu.divide()
            for connection in plans.all {
                let id = connection.id
                menu.item(
                    connection.summary, on: !showingOverview && plans.active === connection,
                    enabled: canSelectPlan
                ) { self.viewPlan(id) }
            }
            menu.divide()
        } else if let current = plans.active {
            menu.item(current.provider.origin.title + " · " + current.id.title)
        }
    }

    func openSources() {
        let menu = NSMenu(native: L10n.text("选择来源", "Connect a source"))
        populateSources(menu)
        presentMenu(menu)
    }

    func populateSources(_ group: NSMenu) {
        let enabled = canSelectPlan
        if demo {
            group.item(L10n.text("模拟账本", "Demo ledger"), on: !hasPlan, enabled: enabled) {
                self.change(.standard)
            }
            group.group(L10n.text("试用样例", "Try sample data")) { sub in
                for id in PlanID.allCases {
                    let connected = self.plans[id]?.provider.origin == .sample
                    sub.item(id.title, on: connected, enabled: enabled) {
                        if connected { self.removePlan(id) } else { self.selectPlan(.sample(id)) }
                    }
                }
            }
            return
        }
        group.item(
            needsSetup
                ? L10n.text("选择第一个来源", "Choose your first source")
                : L10n.text("可多选 · 再次点选可移除", "Select multiple · Click again to remove"))
        if !enabled { group.item(L10n.text("请先完成当前交互或导出", "Finish the current interaction first")) }
        for id in PlanID.allCases {
            let connected = plans[id]?.provider.origin == .live
            if id == .antigravity {
                group.group(id.title, on: connected) { self.antigravityMenu($0, enabled: enabled) }
            } else {
                let name = id.title + (id == .vercel && !connected ? "…" : "")
                group.item(name, on: connected, enabled: enabled) {
                    if connected { self.removePlan(id) } else { self.connectOrRecover(id) }
                }
            }
        }
        if plans[.vercel]?.provider.origin == .live {
            group.item(L10n.text("更换 Vercel 密钥…", "Change Vercel key…"), "key", enabled: enabled) {
                self.promptForGatewayKey()
            }
        }
        group.divide()
        group.group(L10n.text("导入额度 JSON", "Import quota JSON")) { sub in
            for id in PlanID.allCases {
                sub.item(id.title + "…", on: self.plans[id]?.provider.origin == .file, enabled: enabled) {
                    self.importPlan(id)
                }
            }
        }
        for connection in plans.all where connection.provider.origin == .file {
            let id = connection.id
            group.item(L10n.text("移除快照 · ", "Remove snapshot · ") + id.title, enabled: enabled) {
                self.removePlan(id)
            }
        }
    }

    func connectOrRecover(_ id: PlanID) {
        guard !demo, !testing, canSelectPlan else { return }
        if id == .antigravity
            && (PlanTransport.antigravityClient == nil || plans[id]?.failure == .authentication
                || antigravitySetup != nil)
        {
            let menu = NSMenu(native: id.title)
            antigravityMenu(menu, enabled: true)
            presentMenu(menu)
        } else if id == .vercel
            && (plans[id]?.failure == .authentication
                || (plans[id]?.provider.origin != .live && (gatewayKey ?? "").isEmpty))
        {
            promptForGatewayKey()
        } else if id == .codex && !PlanTransport.codexAvailable {
            alert(
                L10n.text("未检测到 Codex", "Codex not found"),
                L10n.text(
                    "安装并登录 Codex 桌面版后，再点一次 Codex。",
                    "Install and sign in to the Codex app, then select Codex again."))
        } else if plans[id]?.provider.origin == .live {
            retryQuota(id)
        } else {
            selectPlan(PlanTransport.provider(id, key: id == .vercel ? gatewayKey : nil))
        }
    }

    private func promptForGatewayKey() {
        let id = PlanID.vercel
        let prompt = NSAlert()
        prompt.messageText = PlanID.vercel.title
        prompt.informativeText = L10n.text(
            "输入 AI Gateway 密钥，仅用于本次运行读取额度。不会保存或调用模型。",
            "Enter an AI Gateway key for this session. Only the credit balance endpoint is queried. The key is never saved."
        )
        prompt.addButton(withTitle: L10n.text("连接", "Connect"))
        prompt.addButton(withTitle: L10n.text("取消", "Cancel")).keyEquivalent = "\u{1b}"
        let field = SecureInputField(frame: boxRect(0, 0, 280, 25))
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
        guard plans.all.contains(where: { $0.automatic }) else { return }
        menu.group(L10n.text("低额度提醒", "Low quota alert"), "bell") { sub in
            sub.item(L10n.text("仅适用于有比例的窗口", "Only for windows with a known percentage"))
            for level in [0, 5, 10, 20, 25] {
                let title = level == 0 ? L10n.text("关闭", "Off") : L10n.text("剩余 \(level)%", "\(level)% left")
                sub.item(title, on: self.prefs.lowQuota == level) {
                    self.prefs.lowQuota = level
                    for connection in self.plans.all { connection.pendingWarning = nil }
                    self.updateStatus()
                }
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
