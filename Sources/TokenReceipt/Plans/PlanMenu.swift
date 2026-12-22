import AppKit
import ReceiptCore
import UniformTypeIdentifiers

extension Machine {
    func sourceMenu(_ menu: NSMenu) {
        if demo {
            menu.group(L10n.text("订阅与套餐", "Plans"), "rectangle.stack") { self.sampleSources($0) }
        } else {
            menu.item(ReceiptSettingsWindow.caption + "…", "gearshape") { self.openSettings() }
            menu.divide()
        }
        if !demo && (!plans.live.isEmpty || hasAgents) {
            menu.item(
                L10n.text("汇总小票", "Overview"), "list.bullet.rectangle",
                on: showingOverview, enabled: canSelectPlan
            ) { self.viewOverview() }
        }
        if plans.all.count > 1 || !plans.live.isEmpty || (hasAgents && hasPlan) {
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

    private func sampleSources(_ group: NSMenu) {
        let enabled = canSelectPlan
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
    }

    func connectOrRecover(_ id: PlanID) {
        guard !demo, !testing, canSelectPlan else { return }
        let action = planAction(id)
        switch action {
        case .busy: return
        case .install(let brew): startSetup(.install(brew))
        case .login(let client): startSetup(.login(client))
        case .guide: showAntigravityGuide()
        case .missingCodex:
            alert(
                L10n.text("未检测到 Codex", "Codex not found"),
                L10n.text(
                    "安装并登录 Codex 桌面版后，在「订阅额度」里接入 ChatGPT。",
                    "Install and sign in to the Codex app, then connect ChatGPT under Plan allowances."))
        case .key: promptForGatewayKey()
        case .refresh, .retry: retryQuota(id)
        case .connect: selectPlan(PlanTransport.provider(id, key: id == .vercel ? gatewayKey : nil))
        }
    }

    func promptForGatewayKey() {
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

    func importPlan(_ id: PlanID) {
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
            L10n.text("菜单栏显示读数", "Show reading in menu bar"), "menubar.rectangle", on: prefs.mode != .icon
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

    func languageMenu(_ menu: NSMenu) {
        menu.group(L10n.text("语言", "Language"), "globe") { sub in
            for language in Language.allCases {
                sub.item(language.title, on: L10n.language == language) { self.applyLanguage(language) }
            }
        }
    }

    func applyLanguage(_ language: Language) {
        L10n.language = language
        settingsWindow?.refresh()
        remember(language.rawValue, "language")
        if case .error = scene.paper?.body {
            if hasPlan { scene.load(planErrorPaper(), feed: false) } else { presentFault() }
        } else {
            redrawPaper()
        }
        syncMeter()
    }
}
