import AppKit
import ReceiptCore
import UniformTypeIdentifiers

extension Machine {
    func sourceMenu(_ menu: NSMenu) {
        let enabled = canSelectPlan
        let title = plans.active?.id.title ?? L10n.text("模拟账本", "Demo ledger")
        menu.group(L10n.text("订阅与套餐 · ", "Plans · ") + title, "rectangle.stack") { group in
            group.item(L10n.text("可多选 · 再次点选可移除", "Select multiple · Click again to remove"))
            if !enabled { group.item(L10n.text("请先完成当前交互或导出", "Finish the current interaction first")) }
            if !self.demo && !self.testing {
                for id in PlanID.allCases {
                    let connected = self.plans[id]?.provider.origin == .live
                    if id == .antigravity {
                        group.group(id.title, on: connected) { self.antigravityMenu($0, enabled: enabled) }
                    } else {
                        let name = id.title + (id == .vercel && !connected ? "…" : "")
                        group.item(name, on: connected, enabled: enabled) {
                            if connected { self.removePlan(id) } else { self.connect(id) }
                        }
                    }
                }
                if self.plans[.vercel]?.provider.origin == .live {
                    group.item(L10n.text("更换 Vercel 密钥…", "Change Vercel key…"), "key", enabled: enabled) {
                        self.promptForGatewayKey()
                    }
                }
                group.divide()
            }
            group.item(L10n.text("模拟账本", "Demo ledger"), on: !self.hasPlan, enabled: enabled) {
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
            group.group(L10n.text("导入额度 JSON", "Import quota JSON")) { sub in
                for id in PlanID.allCases {
                    sub.item(id.title + "…", on: self.plans[id]?.provider.origin == .file, enabled: enabled) {
                        self.importPlan(id)
                    }
                }
            }
            if let current = self.plans.active, current.provider.origin == .file {
                group.item(L10n.text("移除当前快照", "Remove current snapshot"), enabled: enabled) {
                    self.removePlan(current.id)
                }
            }
        }
        if plans.all.count > 1 {
            menu.divide()
            for connection in plans.all {
                let id = connection.id
                menu.item(connection.summary, on: plans.active === connection, enabled: enabled) {
                    self.viewPlan(id)
                }
            }
            menu.divide()
        } else if let current = plans.active {
            menu.item(current.provider.origin.title + " · " + current.id.title)
        }
    }

    private func connect(_ id: PlanID) {
        if id == .vercel && (gatewayKey ?? "").isEmpty {
            promptForGatewayKey()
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
