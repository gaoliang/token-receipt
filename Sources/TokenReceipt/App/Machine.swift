import AppKit
import ReceiptCore

enum DisplayMode: Int, Codable, CaseIterable {
    case today, month, both, icon
    var title: String {
        switch self {
        case .today: return L10n.text("今日用量", "Today")
        case .month: return L10n.text("本月用量", "This month")
        case .both: return L10n.text("日月同显", "Today and this month")
        case .icon: return L10n.text("只显示图标", "Icon only")
        }
    }
}

final class Dot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let p = Pen(NSGraphicsContext.current!.cgContext)
        p.fill(boxRect(0.5, 0.5, 5.5, 5.5), 0xffca19, 1, 2.75)
        p.line(boxRect(0.5, 0.5, 5.5, 5.5), 2.75, 0x372000, 0.65, 0.82)
    }
}

@MainActor final class Machine: NSObject, NSApplicationDelegate {
    let testing = args.contains("--smoke-test")
    let demo = args.contains("--demo") || argument("--scenario") != nil
    var forceReduced = false
    lazy var testDomain = "receipt.tests." + UUID().uuidString
    lazy var prefsStore: UserDefaults = {
        if testing { return UserDefaults(suiteName: testDomain)! }
        if demo { return UserDefaults(suiteName: "local.tokenreceipt.demo")! }
        // The main bundle already owns the standard domain. Re-adding its
        // bundle ID as a suite is invalid on newer versions of macOS.
        if Bundle.main.bundleIdentifier != nil { return .standard }
        return UserDefaults(suiteName: "local.tokenreceipt.dev")!
    }()
    var prefs = Preferences() {
        didSet {
            if !testing { prefsStore.set(try? JSONEncoder().encode(prefs), forKey: "preferences") }
            settingsWindow?.refresh()
        }
    }
    var settingsWindow: ReceiptSettingsWindow?
    let panel = PrinterPanel(
        contentRect: boxRect(0, 0, 390, 856), styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    lazy var scene = Scene(self, cpu: args.contains("--cpu"))
    var status: NSStatusItem!
    private var receiptIcon: NSImage?
    var monitor: Any?
    var dot = Dot()
    var visible = false
    var menuDepth = 0
    var dialogDepth = 0
    var exporter: Exporter!
    var landing = Landing()
    var fetchingLedger = false
    var fetching: Bool {
        if showingOverview { return agentTask != nil || plans.live.contains { $0.task != nil } }
        return plans.active.map { $0.task != nil } ?? fetchingLedger
    }
    var autoHide: Timer?
    // A closing drawer may still carry a completed trip awaiting its first feed.
    var finishing: Bool { ride?.end != nil || pendingTrip != nil }
    var running: Bool { ride != nil && !finishing && ride?.frozen == nil }
    var presentation = UUID()
    var deferredReminder = false
    var sample = false
    var daily: Paper?
    var latest: UsageSnapshot?
    let plans = PlanConnections()
    var agentReader: AgentLogReader?
    var agentTask: Task<Void, Never>?
    var localActivity: AgentActivity?
    var hasAgents: Bool { !demo && !prefs.agents.isEmpty }
    let demoLedger = LedgerSession()
    var ledger: LedgerSession { plans.active?.ledger ?? demoLedger }
    lazy var updates = Updates(self)
    lazy var thermalPrinter = ThermalPrinterController(self)
    var printablePaperForThermal: Paper? {
        if let paper = scene.paper, paper.body.printable { return paper }
        if let daily, daily.body.printable { return daily }
        return nil
    }
    var reminders = Alerts()
    var stamps = MarkBook()
    var ride: Ride?
    var planStart: [PlanID: UsageSnapshot]?
    var lastTrip: Trip?
    var pendingTrip: Trip?
    let meterReads = MeterReads()
    var meterTimer: Timer?
    var pollTimer: Timer?
    var pendingSnapshot: UsageSnapshot?
    var receiptMark: Mark?, retryTask: Task<Void, Never>?
    var heldMenu: NSMenu?
    var calibrator: Calibration?
    var since = Date()
    var antigravitySetup: AntigravitySetup?
    var setupTask: Task<Void, Never>?
    var quitAfterSetup = false
    var planFailure: PlanError? { plans.active?.failure }
    var hasPlan: Bool { plans.active != nil }
    var showingPlanDetails = false
    var meteringPlans: Bool { !demo && plans.active?.provider.origin == .live }
    var canMeter: Bool { usingDemoLedger || meteringPlans }
    var showingOverview: Bool { !showingPlanDetails && (meteringPlans || hasAgents) }
    var needsSetup: Bool { !demo && !hasPlan && !hasAgents }
    var usingDemoLedger: Bool { demo && !hasPlan }
    var isAutomatic = false
    var initialClock: Date? {
        argument("--at").flatMap(ISO8601DateFormatter().date) ?? (testing ? golden : nil)
    }
    var temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var seed: UInt32? { argument("--seed").flatMap(UInt32.init) ?? (testing ? 42 : nil) }

    func applicationDidFinishLaunching(_ note: Notification) {
        L10n.language =
            argument("--language").flatMap(Language.init(rawValue:))
            ?? (testing
                ? .simplifiedChinese : recall("language").flatMap(Language.init(rawValue:)) ?? .system)
        if let path = argument("--render-dir") {
            Task {
                if args.contains("--plans") {
                    await planProof(path)
                } else {
                    await proof(path)
                }
                exit(0)
            }
            return
        }
        if testing {
            do {
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            } catch {
                print(L10n.text("无法创建测试目录", "Cannot create test folder"), error)
                exit(2)
            }
            exporter = Exporter(Paste(NSPasteboard.withUniqueName()), temporary)
            landing.isolated = true
        } else {
            exporter = Exporter(
                Paste(.general), FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
            if let data = prefsStore.data(forKey: "preferences"),
                let p = try? JSONDecoder().decode(Preferences.self, from: data)
            {
                prefs = p
            }
        }
        landing.manual = prefs.calibration
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = scene
        panel.acceptsMouseMovedEvents = true
        scene.head.skin = prefs.skin
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = status.button else { exit(2) }
        let b = Bitmap(18, 18, 3)
        b.draw { $0.smile(0, 0, 18, 0) }
        let icon = NSImage(cgImage: b.image, size: NSSize(width: 18, height: 18))
        icon.isTemplate = true
        receiptIcon = icon
        button.image = icon
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.target = self
        button.action = #selector(click)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.addSubview(dot)
        button.isEnabled = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(resize), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        #if RECEIPT_INTEGRATION
            runUpdateRehearsal()
        #else
            boot()
            if args.contains("--handoff") { FileHandle.standardOutput.write(Data([0x52])) }
            let introduce = needsSetup && !prefsStore.bool(forKey: "introducedSources")
            let show =
                testing || args.contains("--show") || !prefsStore.bool(forKey: "launched")
                || (introduce && !args.contains("--handoff"))
            if !testing { prefsStore.set(true, forKey: "launched") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                if self.testing { self.smoke() } else if show && !self.visible { self.show() }
            }
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let antigravitySetup else {
            thermalPrinter.shutdown()
            return .terminateNow
        }
        // Wait for Homebrew to leave the installation in a consistent state.
        quitAfterSetup = true
        if case .login = antigravitySetup { setupTask?.cancel() }
        return .terminateLater
    }

    func applicationWillTerminate(_ note: Notification) {
        thermalPrinter.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func click() {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        {
            openMenu(true)
        } else if visible {
            hide()
        } else {
            show()
        }
    }

    @objc func resize() {
        guard status != nil, let button = status.button, let screen = button.window?.screen ?? NSScreen.main
        else { return }
        let area = screen.visibleFrame
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        let valid = anchor.intersects(screen.frame) && anchor.minY > area.maxY - 64
        let top = valid ? min(anchor.minY, area.maxY) : area.maxY
        // Reserve space above the printer without changing local paper
        // coordinates, hit testing or the exported ticket.
        let inset = scene.updateButton.isHidden ? 0 : UpdateButton.height
        let h = scene.logicalHeight + inset
        let s = min(1, (top - area.minY) / h, area.width / 390)
        let width = floor(390 * s)
        let height = floor(h * s)
        let x = (valid ? anchor.midX : area.maxX - width / 2) - width / 2
        let frame = boxRect(round(min(max(x, area.minX), area.maxX - width)), top - height, width, height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        scene.frame = boxRect(0, 0, width, height)
        scene.bounds = boxRect(0, -inset, 390, h)
        scene.needsDisplay = true
    }

    func updateStatus() {
        settingsWindow?.refresh()
        guard let b = status?.button else { return }
        let s = latest
        let day =
            L10n.text("日 ", "Day ")
            + (prefs.dayPercent
                ? percent(s.flatMap { v in v.quota.flatMap { q in v.day.map { $0 / q } } })
                : money(s?.day, compact: true))
        let month =
            L10n.text("月 ", "Mo ") + (prefs.monthPercent ? percent(s?.usage) : money(s?.month, compact: true))
        let text: String
        if let antigravitySetup {
            text = antigravitySetup.title
        } else if needsSetup {
            text = ""
        } else if showingOverview && plans.live.isEmpty {
            let total = localActivity?.tokens ?? 0
            text = prefs.mode == .icon ? "" : total > 0 ? countText(total) + " Token" : (fetching ? "…" : "—")
        } else if hasPlan {
            let current = showingOverview ? plans.preferredReading : s
            if prefs.mode == .icon {
                text = ""
            } else if showingOverview, plans.live.count > 1, let current,
                let id = PlanID(rawValue: current.scope.providerID)
            {
                let shortName =
                    current.focus?.modelGroup?.shortName ?? (id == .vercel ? "Token Pass" : id.title)
                let amount = current.restricted == true ? current.planStatus : current.focus?.left ?? "—"
                text = shortName + " " + amount
            } else {
                text = current?.planStatus ?? (fetching ? "…" : "—")
            }
        } else if let summary = s?.nonMonetarySummary, prefs.mode != .icon {
            text = summary
        } else {
            switch prefs.mode {
            case .today: text = day
            case .month: text = month
            case .both: text = day + "  " + month
            case .icon: text = ""
            }
        }
        let offer = updates.available != nil
        scene.updateButton.isHidden = !offer
        if offer {
            scene.updateButton.title = updateTitle
            scene.updateButton.isEnabled = canUpdate
            scene.updateButton.toolTip = updateTitle
        }
        if scene.head.update != offer {
            scene.head.update = offer
            scene.redrawHead()
        }
        b.image = offer ? UpdateButton.icon : receiptIcon
        let caption: String
        if offer && prefs.mode != .icon {
            let action = updates.installing ? L10n.text("更新中", "Updating") : L10n.text("更新", "Update")
            caption = text.isEmpty ? action : text + " · " + action
        } else {
            caption = text
        }
        status.length = caption.isEmpty ? 19 : NSStatusItem.variableLength
        b.title = caption
        b.imagePosition = caption.isEmpty ? .imageOnly : .imageLeading
        let name =
            needsSetup
            ? L10n.text("Token 小票 · 点击接入", "Token Receipt · Click to connect")
            : showingOverview
                ? L10n.text("Token 小票 · 汇总", "Token Receipt · Overview")
                : ledger.source.map { $0.plan.title + " · " + $0.origin.title }
                    ?? L10n.text("Token 小票 · 演示数据", "Token Receipt · Demo data")
        let title =
            name + (running ? L10n.text(" · 打表中", " · Meter running") : "")
            + (text.isEmpty ? "" : "\n" + text)
        let others = plans.all.filter { $0 !== plans.active }.map { "\n" + $0.summary }.joined()
        let detail = showingOverview ? plans.all.map { "\n" + $0.summary }.joined() : statusDetail(s) + others
        let hint = offer ? updateTitle + "\n" : ""
        b.toolTip = hint + title + detail
        b.setAccessibilityLabel(hint + title + detail)
        b.layoutSubtreeIfNeeded()
        positionDot()
        dot.isHidden = !running
        b.highlight(visible && dialogDepth == 0)
        DispatchQueue.main.async { [weak self] in self?.positionDot() }
        if visible { resize() }
    }

    func reveal(_ auto: Bool = false) {
        guard dialogDepth == 0 else { return }
        if !visible { presentation = UUID() }
        visible = true
        resize()
        if let settingsWindow, settingsWindow.isKeyWindow {
            panel.order(.below, relativeTo: settingsWindow.windowNumber)
        } else if auto {
            panel.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(scene)
        }
        status.button?.highlight(true)
        if monitor == nil && !testing {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [
                .leftMouseDown, .rightMouseDown, .otherMouseDown,
            ]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.prefs.pinned, self.menuDepth == 0, self.dialogDepth == 0 else {
                        return
                    }
                    self.hide()
                }
            }
        }
    }

    func hide() {
        presentation = UUID()
        visible = false
        interact()
        scene.close()
        if pendingTrip != nil {
            pendingTrip = nil
            syncMeter()
        }
        meterTimer?.invalidate()
        meterTimer = nil
        pendingSnapshot = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        scene.clearTearGuide()
        panel.orderOut(nil)
        status.button?.highlight(false)
        sample = false
    }

    func interact() {
        autoHide?.invalidate()
        autoHide = nil
        isAutomatic = false
    }

    func title(_ key: Key) -> String {
        switch key {
        case .help: return helpTitle
        case .refresh:
            if needsSetup { return L10n.text("重新检测客户端", "Check installed apps") }
            if showingOverview { return L10n.text("刷新全部来源", "Refresh all sources") }
            return ledger.source?.origin == .file
                ? L10n.text("重印快照", "Reprint snapshot") : L10n.text("刷新用量并打单", "Refresh and print")
        case .settings: return demo ? L10n.text("菜单", "Menu") : ReceiptSettingsWindow.caption
        case .main: return scene.head.main.title
        case .display, .flag:
            return running
                ? (scene.head.drawer > 0 ? L10n.text("收起本趟", "Close meter") : L10n.text("查看本趟", "Show meter"))
                : L10n.text("开始打表", "Start meter")
        case .fold: return L10n.text("收起", "Collapse")
        case .finish: return L10n.text("结束打票", "Finish and print")
        }
    }
}
