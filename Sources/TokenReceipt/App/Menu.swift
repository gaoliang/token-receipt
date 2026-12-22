import AppKit
import ReceiptCore
import ServiceManagement

@MainActor final class Command: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, _ symbol: String?, _ checked: Bool, _ enabled: Bool, _ run: (() -> Void)?) {
        handler = run ?? {}
        super.init(title: title, action: #selector(execute), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        isEnabled = enabled && run != nil
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    @available(*, unavailable) required init(coder: NSCoder) {
        fatalError("Command is constructed programmatically")
    }

    @objc private func execute() {
        let run = handler
        DispatchQueue.main.async { run() }
    }
}

@MainActor extension NSMenu {
    convenience init(native: String) {
        self.init(title: native)
        autoenablesItems = false
    }

    func item(
        _ title: String, _ symbol: String? = nil, on: Bool = false, enabled: Bool = true,
        _ run: (() -> Void)? = nil
    ) {
        addItem(Command(title, symbol, on, enabled, run))
    }

    func group(_ title: String, _ icon: String? = nil, on: Bool = false, build: (NSMenu) -> Void) {
        let submenu = NSMenu(native: title)
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.state = on ? .on : .off
        if let icon { root.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
        build(submenu)
        root.submenu = submenu
        addItem(root)
    }

    func divide() { if items.last?.isSeparatorItem == false { addItem(.separator()) } }
}

extension Machine {
    func openMenu(_ top: Bool) {
        presentMenu(makeMenu(), top: top)
    }

    func presentMenu(_ menu: NSMenu, top: Bool = false) {
        guard menuDepth == 0, dialogDepth == 0, !scene.busy else { return }
        interact()
        scene.commit()
        menuDepth += 1
        heldMenu = menu
        if top, let b = status.button {
            menu.popUp(positioning: nil, at: pt(0, b.isFlipped ? b.bounds.maxY + 2 : -2), in: b)
        } else {
            menu.popUp(positioning: nil, at: pt(230, 50), in: scene)
        }
        heldMenu = nil
        menuDepth -= 1
        status.button?.highlight(visible)
        DispatchQueue.main.async { [weak self] in self?.settled() }
    }

    func makeMenu() -> NSMenu {
        let m = NSMenu(native: L10n.text("Token 小票", "Token Receipt"))
        let trip = scene.paper?.body.taxi == true && visible
        let canExport =
            (!hasPlan || trip || (visible && (showingOverview || planFailure == nil)))
            && scene.paper?.body.printable == true
            && !exporter.busy && !scene.busy && !finishing
        m.item(L10n.text("Token 小票  ·  Token Receipt", "Token Receipt"))
        sourceMenu(m)
        if needsSetup {
            m.divide()
            appearanceMenu(m)
            languageMenu(m)
            generalMenu(m)
            return m
        }
        if hasPlan {
            if !showingOverview, let focus = latest?.focus { m.item(focus.title + " · " + focus.left) }
        }
        if canMeter {
            if finishing {
                m.item(L10n.text("正在结单…", "Finishing…"))
            } else if running {
                m.item(L10n.text("查看本趟", "Show meter"), "stopwatch") {
                    if !self.visible { self.show() }
                    if self.scene.head.drawer == 0 { self.toggleDrawer() }
                }
                if usingDemoLedger && ride?.origin != nil && ride?.origin?.total == nil {
                    m.item(L10n.text("从现在重新计费", "Restart meter now"), "arrow.clockwise") {
                        self.ride = nil
                        self.startMeter()
                    }
                }
                m.item(L10n.text("结束打票", "Finish and print"), "ticket") { self.finishMeter() }
                m.items.last?.identifier = NSUserInterfaceItemIdentifier("finishMeter")
            } else {
                m.item(L10n.text("开始打表", "Start meter"), "stopwatch") { self.startMeter() }
                m.items.last?.identifier = NSUserInterfaceItemIdentifier("startMeter")
                if let lastTrip, !trip {
                    m.item(L10n.text("补打上趟行程票", "Reprint last trip"), "printer.fill") {
                        self.printTrip(lastTrip)
                    }
                }
                if trip {
                    m.item(
                        hasPlan
                            ? L10n.text("返回订阅票", "Back to plans")
                            : L10n.text("返回日常票", "Back to daily receipt"), "arrow.uturn.backward"
                    ) { self.back() }
                }
            }
        }
        m.divide()
        if !hasPlan && !trip, let summary = ledger.valid?.nonMonetarySummary {
            if prefs.items.contains(.balance) { m.item(summary) }
        } else if !hasPlan && !trip, let s = ledger.valid {
            if prefs.items.contains(.month) {
                let extra =
                    prefs.items.contains(.extra)
                    ? L10n.text("    加量包  ", "   Add-ons  ") + money(s.extraMonth) : ""
                m.item(L10n.text("本月套餐内  ", "Monthly usage  ") + money(s.period?.used?.amount) + extra)
            }
            if prefs.items.contains(.balance) {
                m.item(
                    L10n.text("套餐上限  ", "Plan limit  ") + money(s.quota)
                        + L10n.text("    加量包剩余  ", "   Add-ons left  ") + money(s.extraLeft))
            }
        }
        if canExport { m.item(L10n.text("下拉撕票或点小票复制图片", "Pull down to tear or click to copy")) }
        m.divide()
        m.item(title(.refresh), "arrow.clockwise", enabled: !fetching && !finishing) { self.refresh(.manual) }
        if canExport {
            m.item(L10n.text("复制小票图片", "Copy receipt image"), "doc.on.doc") {
                self.scene.exportReceipt(.copy, explicit: true)
            }
            m.item(L10n.text("保存到下载文件夹", "Save to Downloads"), "square.and.arrow.down") {
                self.scene.exportReceipt(.file, explicit: true)
            }
        }
        if usingDemoLedger { demoMenu(m, trip: trip) }
        m.divide()
        if hasPlan {
            planDisplayMenu(m)
        } else {
            contentMenu(m)
            displayMenu(m)
        }
        appearanceMenu(m)
        if hasPlan { planAlerts(m) } else { reminderMenu(m) }
        if !hasPlan || plans.all.contains(where: { $0.automatic }) { intervalMenu(m) }
        languageMenu(m)
        generalMenu(m)
        return m
    }

    private func demoMenu(_ m: NSMenu, trip: Bool) {
        m.group(L10n.text("模拟场景 · ", "Demo · ") + ledger.scenario.title, "theatermasks") { group in
            for s in Scenario.allCases {
                group.item(
                    s.title, on: self.ledger.scenario == s, enabled: self.ride == nil && !self.finishing
                ) { self.change(s) }
            }
            group.divide()
            if self.ride != nil { group.item(L10n.text("结束本趟后可切换场景", "Finish metering to switch scenarios")) }
            group.item(
                L10n.text("演示一趟 · 从 16:20 开始", "Sample trip from 16:20"), "clock",
                enabled: self.ride == nil && !self.finishing
            ) {
                self.change(.standard, boarding)
            }
            if self.ledger.scenario == .threshold {
                group.item(L10n.text("推进一步", "Advance one step")) { self.advanceClock() }
                group.item(L10n.text("推进三档", "Advance three steps")) { self.advanceClock(3) }
            } else if !self.ledger.scenario.fault {
                group.item(
                    self.ledger.scenario == .midnight
                        ? L10n.text("推进 20 秒", "Advance 20 seconds")
                        : L10n.text("快进 42 分 18 秒", "Advance 42 min 18 sec"), enabled: !self.finishing
                ) { self.advanceClock() }
            }
            group.item(
                L10n.text("恢复标准演示", "Reset demo"), "arrow.counterclockwise",
                enabled: self.ride == nil && !self.finishing
            ) {
                self.change(.standard)
            }
        }
        if !trip {
            m.item(
                sample ? L10n.text("返回日常票", "Back to daily receipt") : L10n.text("试打样票", "Print sample"),
                "receipt", enabled: !finishing
            ) {
                self.sample ? self.back() : self.sampleTicket()
            }
        }
    }

    private func contentMenu(_ m: NSMenu) {
        m.group(L10n.text("票面内容", "Receipt details"), "list.bullet.rectangle") { sub in
            for field in Item.allCases {
                let on = self.prefs.items.contains(field)
                sub.item(field.title, on: on, enabled: !self.fetching || on) {
                    if on { self.prefs.items.remove(field) } else { self.prefs.items.insert(field) }
                    self.redrawPaper()
                }
            }
            sub.divide()
            for (label, preset) in [
                (L10n.text("恢复默认", "Restore defaults"), Item.normal),
                (L10n.text("全部开启", "Show all"), Item.all),
            ] {
                sub.item(label, enabled: self.prefs.items != preset && !self.fetching) {
                    self.prefs.items = preset
                    self.redrawPaper()
                }
            }
        }
    }

    private func appearanceMenu(_ m: NSMenu) {
        m.group(L10n.text("小票风格 · ", "Paper · ") + prefs.roll.title, "paintpalette") { sub in
            for value in Roll.allCases {
                sub.item(value.title, on: value == self.prefs.roll) {
                    self.prefs.roll = value
                    self.redrawPaper()
                }
            }
        }
        m.group(L10n.text("机身 · ", "Printer · ") + prefs.skin.title, "printer") { sub in
            for value in Skin.allCases {
                sub.item(value.title, on: value == self.prefs.skin) {
                    self.prefs.skin = value
                    self.scene.head.skin = value
                    self.scene.redrawHead()
                }
            }
        }
        m.group(L10n.text("撕票后 · ", "After tearing · ") + prefs.destination.title, "scissors") { sub in
            for value in Destination.allCases {
                sub.item(value.title, on: value == self.prefs.destination) {
                    self.prefs.destination = value
                }
            }
            sub.divide()
            sub.item(L10n.text("校准下载位置…", "Calibrate Downloads position…"), "scope") { self.calibrate() }
            if self.prefs.calibration != nil {
                sub.item(L10n.text("恢复自动定位", "Detect automatically")) {
                    self.prefs.calibration = nil
                    self.landing.manual = nil
                }
            }
        }
    }

    private func generalMenu(_ m: NSMenu) {
        m.item(L10n.text("保持展开", "Keep open"), "pin", on: prefs.pinned) { self.prefs.pinned.toggle() }
        m.item(L10n.text("打印音效", "Printer sounds"), "speaker.wave.2", on: prefs.sound) {
            self.prefs.sound.toggle()
            if !self.prefs.sound { self.scene.stopSound() }
        }
        if releaseEnabled {
            let service = SMAppService.mainApp
            m.item(L10n.text("登录时启动", "Launch at login"), "power", on: service.status == .enabled) {
                do {
                    switch service.status {
                    case .enabled: try service.unregister()
                    case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
                    default: try service.register()
                    }
                } catch {
                    self.alert(
                        L10n.text("无法设置登录项", "Could not set login item"),
                        L10n.text("请移入“应用程序”目录后重试。", "Move the app to Applications and try again. ")
                            + error.localizedDescription)
                }
            }
        }
        m.divide()
        m.item(L10n.text("说明与反馈", "Help and feedback"), "questionmark.circle") { self.help() }
        updateMenu(m)
        m.item(L10n.text("退出 Token 小票", "Quit Token Receipt"), "power.circle") { NSApp.terminate(nil) }
    }

    func displayMenu(_ menu: NSMenu) {
        func unit(_ m: DisplayMode) -> String {
            switch m {
            case .today: return prefs.dayPercent ? L10n.text("百分比", "Percent") : L10n.text("金额", "Amount")
            case .month: return prefs.monthPercent ? L10n.text("百分比", "Percent") : L10n.text("金额", "Amount")
            default: return ""
            }
        }
        let label = prefs.mode.title + (unit(prefs.mode).isEmpty ? "" : " · " + unit(prefs.mode))
        menu.group(L10n.text("菜单栏 · ", "Menu bar · ") + label, "menubar.rectangle") { sub in
            for mode in [DisplayMode.today, .month] {
                sub.group(mode.title + " · " + unit(mode)) { choices in
                    for asPercent in [false, true] {
                        let selected = mode == .today ? self.prefs.dayPercent : self.prefs.monthPercent
                        choices.item(
                            asPercent ? L10n.text("百分比", "Percent") : L10n.text("金额", "Amount"),
                            on: asPercent == selected
                        ) {
                            if mode == .today {
                                self.prefs.dayPercent = asPercent
                            } else {
                                self.prefs.monthPercent = asPercent
                            }
                            if self.prefs.mode != .both { self.prefs.mode = mode }
                            self.statusChanged()
                        }
                    }
                    if self.prefs.mode == .both {
                        choices.item(
                            mode == .today
                                ? L10n.text("只显示今日", "Today only") : L10n.text("只显示本月", "This month only")
                        ) {
                            self.prefs.mode = mode
                            self.statusChanged()
                        }
                    }
                }
            }
            for mode in [DisplayMode.both, .icon] {
                sub.item(mode.title, on: self.prefs.mode == mode) {
                    self.prefs.mode = mode
                    self.statusChanged()
                }
            }
        }
    }

    func statusChanged() {
        updateStatus()
        refresh(.poll)
    }

    func reminderMenu(_ m: NSMenu) {
        func label(_ mode: Int) -> String {
            mode == 0 || mode != prefs.alert
                ? L10n.text("关闭", "Off")
                : (mode == 1
                    ? L10n.text("每 $\(prefs.dollars)", "Every $\(prefs.dollars)")
                    : L10n.text("每 \(prefs.percentage)%", "Every \(prefs.percentage)%"))
        }
        m.group(L10n.text("用量提醒 · ", "Usage alert · ") + label(prefs.alert), "bell") { sub in
            sub.item(L10n.text("关闭", "Off"), on: self.prefs.alert == 0) { self.setAlert(0, 0) }
            for mode in 1...2 {
                let amount = mode == 1
                if amount && self.ledger.valid?.nonMonetarySummary != nil { continue }
                let current = amount ? self.prefs.dollars : self.prefs.percentage
                sub.group(
                    (amount ? L10n.text("按金额 · ", "Amount · ") : L10n.text("按百分比 · ", "Percent · "))
                        + label(mode)
                ) { options in
                    let numbers =
                        amount ? [1, 5, 10, 25, 50, 100, 200, 500, 1000] : [5, 10, 20, 25, 50, 100]
                    for step in Set(numbers + [current]).sorted() {
                        options.item(
                            amount
                                ? L10n.text("本月每 $\(step)", "Every $\(step) this month")
                                : L10n.text("本月每 \(step)%", "Every \(step)% this month"),
                            on: self.prefs.alert == mode && current == step
                        ) { self.setAlert(mode, step) }
                    }
                    options.item(
                        amount
                            ? L10n.text("自定义金额…", "Custom amount…") : L10n.text("自定义百分比…", "Custom percent…")
                    ) { self.customAlert(mode, current) }
                }
            }
        }
        func hourLabel(_ n: Int?) -> String {
            n.map { String(format: L10n.text("%02d:00 北京时间", "%02d:00 Beijing time"), $0) }
                ?? L10n.text("关闭", "Off")
        }
        m.group(L10n.text("每日小票 · ", "Daily receipt · ") + hourLabel(prefs.hour), "clock") { sub in
            for n in [nil] + (0...23).map({ Optional($0) }) {
                sub.item(hourLabel(n), on: n == self.prefs.hour) {
                    self.prefs.hour = n
                    self.since = self.ledger.now
                    self.wake()
                }
            }
        }
    }

    func intervalMenu(_ m: NSMenu) {
        m.group(L10n.text("检查间隔 · \(prefs.minutes) 分钟", "Refresh · \(prefs.minutes) min"), "timer") { sub in
            for n in [5, 10, 15, 30, 60] {
                sub.item(L10n.text("\(n) 分钟", "\(n) min"), on: n == self.prefs.minutes) {
                    self.prefs.minutes = n
                    self.wake()
                }
            }
        }
    }

    func setAlert(_ mode: Int, _ value: Int) {
        guard mode != prefs.alert || (mode != 0 && prefs.plan.step != value) else { return }
        prefs.alert = mode
        if mode == 1 { prefs.dollars = value } else if mode == 2 { prefs.percentage = value }
        if ledger.scenario == .threshold && ride == nil {
            ledger.configure(.threshold, ledger.now, prefs.plan)
            refresh(.manual)
        } else {
            refresh(.startup)
        }
    }
}
