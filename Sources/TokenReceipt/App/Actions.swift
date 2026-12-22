import AppKit
import ReceiptCore

extension Machine {
    func remember<T: Encodable>(_ value: T, _ key: String) {
        prefsStore.set(try? JSONEncoder().encode(value), forKey: key)
    }

    func recall<T: Decodable>(_ key: String) -> T? {
        guard let data = prefsStore.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func boot() {
        if demo {
            stamps = recall("marks") ?? MarkBook()
            reminders = recall("alerts") ?? Alerts()
            let initial = argument("--scenario").flatMap(Scenario.init(rawValue:)) ?? .standard
            demoLedger.configure(initial, initialClock, prefs.plan)
            restoreRide()
        } else {
            if let saved: MeterRecovery = recall("meter"), saved.ride.scope.providerID == "mock" {
                prefsStore.removeObject(forKey: "meter")
            }
        }
        if ride == nil, !testing { restorePlans() }
        if meteringPlans { restorePlanMeter() }
        since = ledger.now
        updateStatus()
        if !needsSetup && !ledger.scenario.fault
            && (hasPlan || hasAgents || !prefs.fields.isEmpty || prefs.hour != nil || args.contains("--show")
                || testing)
        {
            refresh(.startup)
        }
        if !testing {
            pollTimer = Timer.scheduledTimer(
                timeInterval: 60, target: self, selector: #selector(wake), userInfo: nil, repeats: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.wake() }
        }
    }

    func positionDot() {
        guard let b = status.button else { return }
        let icon = b.cell?.imageRect(forBounds: b.bounds) ?? .zero
        dot.frame = boxRect(icon.maxX - 6, b.isFlipped ? icon.minY : icon.maxY - 6.5, 6.5, 6.5)
    }

    func statusDetail(_ s: UsageSnapshot?) -> String {
        if hasPlan {
            if let failure = planFailure { return "\n" + failure.message }
            guard let s else { return "" }
            return "\n"
                + s.windows.map {
                    $0.title + "  " + $0.left + " · " + $0.resetLabel(in: s.tz)
                }.joined(separator: "\n")
        }
        guard let s, prefs.mode != .icon else { return "" }
        if let summary = s.nonMonetarySummary { return "\n" + summary }
        var info = [String]()
        if [.today, .both].contains(prefs.mode) {
            info.append(
                L10n.text("今日 ", "Today ") + money(s.day)
                    + (prefs.dayPercent ? L10n.text(" / 月额度 ", " / Monthly limit ") + money(s.quota) : ""))
        }
        if [.month, .both].contains(prefs.mode) {
            let plan =
                L10n.text("本月套餐 ", "Month used ") + money(s.period?.used?.amount) + " / " + money(s.quota)
            info.append(prefs.monthPercent ? plan : L10n.text("本月 ", "This month ") + money(s.month))
        }
        if let last = ledger.lastSuccess {
            info.append(dateText(last, "MM/dd HH:mm:ss", s.tz) + " · " + s.zoneID)
        }
        if ledger.scenario.fault { info.append(L10n.text("离线", "Offline")) }
        return "\n" + info.joined(separator: "\n")
    }

    func key(_ k: Key) {
        interact()
        if scene.busy && !(scene.state == .flying && k == .main) { return }
        switch k {
        case .settings: openSettings()
        case .help: help()
        case .refresh: refresh(.manual)
        case .main:
            if needsSetup || scene.head.main == .connect || scene.head.main == .settings {
                openSettings()
            } else if scene.head.main == .refresh {
                refresh(.manual)
            } else if scene.paper?.body.taxi == true {
                back()
            } else if case .error = scene.paper?.body {
                retry()
            } else if case .overview(let overview) = scene.paper?.body, let id = overview.retryTarget {
                connectOrRecover(id)
            } else if showingOverview {
                updateOverview(open: true)
            } else if let p = scene.paper ?? daily {
                scene.load(p)
            } else {
                show()
            }
        case .flag, .display:
            if running { toggleDrawer() } else { startMeter() }
        case .fold: scene.drawer(false)
        case .finish: finishMeter()
        }
    }

    func show() {
        interact()
        reveal()
        syncMeter()
        if finishing { return }
        sample = false
        if needsSetup {
            showWelcome()
            return
        }
        if hasPlan || hasAgents {
            showPlan()
            return
        }
        if ledger.scenario.fault {
            presentFault()
            return
        }
        if let current = ledger.valid, let p = daily, case .daily(let s, _) = p.body,
            s.valid(ledger.scope, ledger.now), current.revision == s.revision, current.windows == s.windows
        {
            scene.load(p)
            if ledger.now.timeIntervalSince(ledger.confirmed ?? .distantPast) > 300 { refresh(.poll) }
        } else if let s = ledger.valid {
            present(s, mark: testing ? .golden : nil)
        } else {
            refresh(.open)
        }
    }

    func present(_ s: UsageSnapshot, mark: Mark? = nil, feed: Bool = true) {
        pendingSnapshot = nil
        let stamp = s.origin != nil ? .golden : mark ?? stamps.take(s, prefs.items) { Int.random(in: 0..<$0) }
        if mark == nil && s.origin == nil { remember(stamps, "marks") }
        let paper = Paper(
            .daily(s, stamp), prefs.items, prefs.roll, seed ?? .random(in: .min ... .max), help: publicHelp)
        if !sample && mark != .stub {
            daily = paper
            receiptMark = stamp
        }
        scene.load(paper, feed: feed)
    }

    func back() {
        sample = false
        if !visible { reveal() }
        if hasPlan || hasAgents {
            showPlan()
            return
        }
        if let s = ledger.valid, !ledger.scenario.fault {
            if let daily, case .daily(let data, _) = daily.body, data.revision == s.revision {
                scene.load(rebuild(daily))
            } else {
                present(s)
            }
        } else {
            show()
        }
    }

    func sampleTicket() {
        guard !finishing, usingDemoLedger else { return }
        interact()
        reveal()
        sample = true
        present(.example, mark: .sample)
    }

    func torn(_ taxi: Bool) {
        if taxi && visible {
            back()
        } else if !taxi {
            pendingSnapshot = nil
            resize()
        }
    }

    func rebuild(_ old: Paper, using update: UsageSnapshot? = nil) -> Paper {
        var body = old.body
        if case .daily(let snapshot, let printed) = old.body {
            let s = update ?? snapshot
            let bound = old.id == daily?.id ? (receiptMark ?? printed) : printed
            let preserved =
                s.origin != nil || Mark.general.contains(bound) || bound == .sample || bound == .stub
                || Mark.matching(s, prefs.items).contains(bound)
            body = .daily(s, preserved ? bound : Mark.general[Int(old.seed) % Mark.general.count])
        }
        let p = Paper(body, prefs.items, prefs.roll, old.seed, id: old.id, help: publicHelp)
        if old.id == daily?.id { daily = p }
        return p
    }

    func redrawPaper() {
        if let daily, scene.paper?.id != daily.id { self.daily = rebuild(daily) }
        guard let p = scene.paper, !scene.busy else { return }
        scene.load(rebuild(p), feed: false)
        syncMeter()
    }

    func change(_ scenario: Scenario, _ at: Date? = nil) {
        guard demo, ride == nil, !finishing, !scene.busy, !exporter.busy else { return }
        let leavingPlans = hasPlan
        if leavingPlans {
            plans.clear()
            rememberPlans()
        }
        retryTask?.cancel()
        fetchingLedger = false
        pendingSnapshot = nil
        sample = false
        interact()
        let old = ledger.scope
        ledger.configure(scenario, at ?? initialClock, prefs.plan)
        if leavingPlans || old != ledger.scope || at != nil || ledger.valid == nil {
            invalidatePaper()
        }
        if scenario.fault {
            reveal()
            presentFault()
        } else {
            refresh(.manual)
        }
    }

    func presentFault() {
        let generation = ledger.generation
        if ledger.scenario == .offline {
            latest = ledger.valid
            if let s = ledger.valid {
                present(s, mark: .stub)
            } else {
                scene.load(
                    Paper(
                        .error(L10n.text("离线 · 今天还没有存根", "Offline · No saved receipt today")), prefs.items,
                        prefs.roll))
            }
        } else {
            fetchingLedger = true
            latest = nil
            let loading = Paper(.loading, prefs.items, prefs.roll)
            scene.load(loading)
            retryTask?.cancel()
            retryTask = Task {
                do { try await pause(0.82) } catch { return }
                guard generation == ledger.generation else { return }
                fetchingLedger = false
                guard visible, scene.paper?.id == loading.id else { return }
                scene.load(
                    Paper(
                        .error(L10n.text("模拟账本暂时没有响应", "The demo ledger is unavailable")), prefs.items,
                        prefs.roll))
            }
        }
        updateStatus()
    }

    func retry() {
        if let active = plans.active, active.provider.origin == .live,
            active.failure == .authentication || active.failure == .missingTool
        {
            connectOrRecover(active.id)
            return
        }
        if hasPlan {
            refreshPlan(.manual)
            return
        }
        ledger.generation = UUID()
        ledger.scenario = Scenario(rawValue: ledger.scope.localAccountKey) ?? .standard
        fetchingLedger = false
        refresh(.manual)
    }

    enum Request { case startup, open, manual, poll, step }

    func refresh(_ why: Request) {
        if needsSetup {
            if why == .manual { showWelcome() }
            return
        }
        if hasAgents && (why == .startup || showingOverview) {
            refreshAgents(force: why == .manual)
            if !hasPlan {
                if why == .manual { show() }
                return
            }
        }
        if hasPlan {
            refreshPlan(why)
            return
        }
        if why == .manual && ledger.scenario.fault {
            reveal()
            presentFault()
            return
        }
        if why == .manual || why == .open {
            sample = false
            interact()
            reveal()
        }
        guard !ledger.scenario.fault, !finishing else { return }
        if fetching && why == .poll { return }
        if why == .manual && fetching { return }
        let key = ledger.generation
        let session = presentation
        let wasVisible = visible
        let prior = scene.paper?.id
        if why == .manual {
            fetchingLedger = true
            scene.tips()
        }
        var fields = prefs.fields
        let time = ledger.now
        let dailyDue = reminders.dailyDue(
            ledger.scope, prefs.plan, since, time, ledger.cached?.tz ?? ReceiptCore.zone)
        if why != .poll || dailyDue || (visible && scene.paper != nil) { fields = Set(Field.allCases) }
        if fields.isEmpty { return }
        Task {
            guard !hasPlan, key == demoLedger.generation else { return }
            defer {
                if key == ledger.generation && why == .manual {
                    fetchingLedger = false
                    scene.tips()
                }
            }
            do {
                var result = try await demoLedger.fetch(fields)
                guard key == ledger.generation else { return }
                let commit = why != .startup
                var reason = reminders.evaluate(result, prefs.plan, since, commit: false)
                if reason != nil && !result.complete {
                    result = try await demoLedger.fetch(Set(Field.allCases))
                }
                guard key == ledger.generation else { return }
                latest = result
                updateStatus()
                let canDisplay =
                    (!updates.installing || why == .manual || why == .open) && menuDepth == 0
                    && dialogDepth == 0 && !scene.busy && !scene.head.editing && !exporter.busy && !finishing
                let explicit =
                    (why == .open || why == .manual) && visible && session == presentation && wasVisible
                    && prior == scene.paper?.id
                let notify =
                    commit && reason != nil && !sample && (!visible || scene.paper?.body.taxi != true)
                    && canDisplay && session == presentation
                deferredReminder = commit && reason != nil && !notify
                if (explicit && canDisplay) || notify {
                    if !visible {
                        reveal(true)
                        isAutomatic = true
                    }
                    present(result, mark: testing ? .golden : nil)
                    if notify {
                        reason = reminders.evaluate(result, prefs.plan, since, commit: true)
                        if let reason { scene.toast(reason, true) }
                        if isAutomatic { scheduleHide() }
                    }
                } else if (why == .poll || why == .step) && session == presentation && visible && !sample
                    && prior == daily?.id && scene.paper?.id == prior && result.complete
                {
                    pendingSnapshot = result
                    settled()
                }
                remember(reminders, "alerts")
            } catch is CancellationError {} catch {
                guard key == ledger.generation else { return }
                latest = ledger.valid
                updateStatus()
                if visible && session == presentation && why != .poll && scene.paper?.id == prior {
                    scene.load(
                        Paper(
                            .error(L10n.text("请检查模拟场景", "Check the demo scenario")), prefs.items, prefs.roll))
                }
            }
        }
    }

    func settled() {
        defer { if hasPlan { deliverQuotaWarnings() } }
        guard scene.paper?.body.taxi != true else { return }
        if showingOverview {
            updateOverview()
            return
        }
        if hasPlan, visible, scene.state == .resting, planFailure != nil, scene.paper?.body.printable == true
        {
            scene.load(planErrorPaper(), feed: false)
            return
        }
        guard let s = pendingSnapshot, let p = scene.paper, scene.state == .resting,
            p.id == daily?.id, s.valid(ledger.scope, ledger.now), visible, !sample, !finishing,
            !scene.head.editing, !exporter.busy, menuDepth == 0, dialogDepth == 0
        else { return }
        pendingSnapshot = nil
        if case .daily(let old, _) = p.body,
            hasPlan ? old != s : old.revision != s.revision || old.windows != s.windows
        {
            scene.load(rebuild(p, using: s), feed: false)
        }
    }

    func scheduleHide() {
        autoHide?.invalidate()
        autoHide = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isAutomatic, !self.prefs.pinned, self.menuDepth == 0,
                    self.dialogDepth == 0, !self.scene.busy
                else { return }
                if !self.panel.frame.contains(NSEvent.mouseLocation) { self.hide() }
            }
        }
    }

    @objc func wake() {
        updates.due()
        guard !needsSetup else { return }
        if hasAgents { refreshAgents() }
        if hasPlan || hasAgents {
            pollPlan()
            return
        }
        let now = ledger.now
        if latest?.valid(ledger.scope, now) == false {
            latest = nil
            daily = nil
            updateStatus()
            if visible && !sample && scene.paper?.body.taxi == false && !scene.busy {
                if ledger.scenario.fault {
                    presentFault()
                } else {
                    refresh(.open)
                    return
                }
            }
        }
        if running && visible { refreshMeter() }
        let due = reminders.dailyDue(
            ledger.scope, prefs.plan, since, now, ledger.cached?.tz ?? ReceiptCore.zone)
        let last = ledger.lastSuccess ?? .distantPast
        if deferredReminder || due || (ledger.lastAttempt ?? .distantPast) > last
            || now.timeIntervalSince(last) >= Double(prefs.minutes * 60)
        {
            refresh(.poll)
        }
    }

    func advanceClock(_ steps: Int = 1) {
        guard !finishing else { return }
        ledger.advance(prefs.plan, steps)
        persistRide()
        refreshMeter()
        refresh(.step)
    }
}
