import AppKit
import ReceiptCore

/// Trigger once when a known window crosses down through the selected level.
/// A newly connected account or a reset establishes a baseline silently.
struct LowQuotaAlert {
    private var previous = [String: UsageWindow]()
    mutating func observe(_ snapshot: UsageSnapshot, threshold: Int) -> UsageWindow? {
        defer { previous = Dictionary(uniqueKeysWithValues: snapshot.windows.map { ($0.id, $0) }) }
        guard threshold > 0, snapshot.origin == .live else { return nil }
        let used = 1 - Decimal(threshold) / 100
        return snapshot.windows.first { window in
            guard let prior = previous[window.id], prior.descriptor == window.descriptor,
                prior.resetsAt == window.resetsAt, let old = prior.fraction, let now = window.fraction
            else {
                return false
            }
            return old < used && now >= used
        }
    }
}

extension Machine {
    var manualQuota: Bool { plans.active?.manual == true }
    var gatewayKey: String? { ProcessInfo.processInfo.environment["AI_GATEWAY_API_KEY"] }

    func restorePlans() {
        let requested = argument("--plan").flatMap(PlanID.init(rawValue:))
        if demo {
            if let requested { plans.add(.sample(requested), at: initialClock) }
            return
        }
        let saved: [String]? = recall("planSources")
        let legacy: String? = recall("planSource")
        let ids =
            requested.map { [$0] } ?? (saved ?? [legacy].compactMap { $0 }).compactMap(PlanID.init(rawValue:))
        for id in ids.reversed() {
            let item = plans.add(PlanTransport.provider(id, key: id == .vercel ? gatewayKey : nil), at: nil)
            if id == .vercel && (gatewayKey ?? "").isEmpty { item.failure = .authentication }
        }
        if requested == nil && legacy != nil { rememberPlans() }
    }

    func rememberPlans() {
        guard !demo else { return }
        remember(plans.restorable, "planSources")
        prefsStore.removeObject(forKey: "planSource")
    }

    var canSelectPlan: Bool {
        ride == nil && !finishing && !scene.busy && !exporter.busy
    }

    func selectPlan(_ source: PlanProvider) {
        guard canSelectPlan else { return }
        if usingDemoLedger { demoLedger.reset() }
        plans.add(source, at: initialClock)
        showingPlanDetails = source.origin == .file
        rememberPlans()
        invalidatePaper()
        if showingOverview, let added = plans.active {
            interact()
            if !visible { reveal() }
            requestQuota(added)
            updateOverview(open: true)
        } else {
            refreshPlan(.manual)
        }
    }

    /// Browser login may finish after the user has opened another receipt.
    /// Respect a replacement or disconnect, and keep a newly selected receipt in front.
    func completePlanSetup(
        _ source: PlanProvider, replacing previous: PlanConnection?, startedOn generation: UUID
    ) {
        guard plans[source.plan] === previous, ride == nil else { return }
        if canSelectPlan, ledger.generation == generation || plans.active?.id == source.plan {
            selectPlan(source)
        } else if hasPlan {
            let connection = plans.add(source, at: initialClock, focus: false)
            rememberPlans()
            requestQuota(connection)
        }
    }

    func viewPlan(_ id: PlanID) {
        guard canSelectPlan, let connection = plans[id] else { return }
        if plans.active !== connection || showingOverview {
            showingPlanDetails = true
            plans.focus(id)
            rememberPlans()
            invalidatePaper()
            latest = connection.ledger.valid
        }
        interact()
        if !visible { reveal() }
        showPlan()
        updateStatus()
    }

    func removePlan(_ id: PlanID) {
        guard canSelectPlan, let connection = plans[id] else { return }
        if demo && plans.all.count == 1 {
            change(.standard)
            return
        }
        let switching = plans.active === connection || showingOverview
        plans.remove(id)
        rememberPlans()
        if switching {
            showingPlanDetails = false
            invalidatePaper()
            latest = plans.active?.ledger.valid
            if visible {
                if needsSetup { showWelcome() } else { showPlan() }
            }
        }
        updateStatus()
    }

    func invalidatePaper() {
        retryTask?.cancel()
        retryTask = nil
        fetchingLedger = false
        pendingSnapshot = nil
        deferredReminder = false
        lastTrip = nil
        latest = nil
        daily = nil
        receiptMark = nil
        sample = false
        since = ledger.now
        scene.load(nil)
        syncMeter()
    }

    func showWelcome() {
        guard needsSetup else { return }
        prefsStore.set(true, forKey: "introducedSources")
        scene.load(Paper(.welcome(.installed), prefs.items, prefs.roll))
    }

    func viewOverview() {
        guard canSelectPlan, hasAgents || !plans.live.isEmpty else { return }
        if plans.active?.provider.origin != .live, let live = plans.live.first { plans.focus(live.id) }
        showingPlanDetails = false
        invalidatePaper()
        latest = ledger.valid
        show()
        updateStatus()
    }

    var overviewSources: OverviewSources {
        OverviewSources(rows: plans.overviewRows, agents: prefs.agents, activity: localActivity)
    }

    /// Recompute from independent connection states after a drag or modal
    /// interaction. A background read must never restore a torn receipt.
    func updateOverview(open: Bool = false) {
        guard showingOverview, visible, !scene.busy, !scene.head.editing, !exporter.busy, !finishing,
            open || scene.paper?.body.taxi != true,
            menuDepth == 0, dialogDepth == 0, open || scene.state == .resting
        else { return }
        let overview = overviewSources.receipt(prefs.display)
        if !open, case .overview(let old) = scene.paper?.body, old == overview { return }
        let paper = Paper(
            .overview(overview), prefs.items, prefs.roll, seed ?? daily?.seed ?? .random(in: .min ... .max))
        let firstReading = daily == nil && overview.hasReadings
        daily = overview.hasReadings ? paper : nil
        scene.load(paper, feed: firstReading || (open && overview.hasReadings))
    }

    func showPlan() {
        defer { deliverQuotaWarnings() }
        if showingOverview {
            refreshAgents()
            pollPlan()
            updateOverview(open: true)
            return
        }
        if let latest = ledger.valid, planFailure == nil {
            self.latest = latest
            if let daily, case .daily(let displayed, _) = daily.body, displayed == latest {
                scene.load(daily)
            } else {
                present(latest)
            }
            pollPlan()
        } else if fetching {
            scene.load(Paper(.loading, prefs.items, prefs.roll), feed: false)
        } else if manualQuota || planFailure != nil {
            scene.load(planErrorPaper(), feed: false)
        } else {
            refreshPlan(.open)
        }
    }

    func pollPlan() {
        defer { updateOverview() }
        for connection in plans.all where connection.task == nil {
            let session = connection.ledger
            guard connection.provider.origin != .file else { continue }
            if connection.id == .vercel && connection.failure == .authentication { continue }
            let expired = session.cached != nil && session.valid == nil
            if connection.manual {
                if expired {
                    fail(.expired, on: connection)
                } else if connection === plans.active, connection.failure == nil, let current = session.valid,
                    current != latest
                {
                    if showingOverview { latest = current } else { receivePlan(current) }
                    updateStatus()
                }
                continue
            }
            let elapsed = session.now.timeIntervalSince(session.lastAttempt ?? .distantPast)
            if expired || elapsed >= Double(prefs.minutes) * 60 || elapsed < 0 {
                requestQuota(connection)
            }
        }
    }

    func refreshPlan(_ why: Request) {
        guard let connection = plans.active else { return }
        if why == .startup {
            for item in plans.all where !item.manual && item.failure == nil { requestQuota(item) }
            return
        }
        if showingOverview {
            if !visible { reveal() }
            for item in plans.live where !item.manual || (why == .manual && antigravitySetup == nil) {
                if item.id == .vercel && item.failure == .authentication { continue }
                requestQuota(item)
            }
            updateOverview(open: scene.paper == nil)
            return
        }
        if connection.manual && (antigravitySetup != nil || why != .manual) { return }
        if connection.provider.origin == .file, let latest {
            if !visible { reveal() }
            present(latest)
            return
        }
        if why == .manual || why == .open {
            interact()
            if !visible { reveal() }
            scene.load(Paper(.loading, prefs.items, prefs.roll), feed: false)
        }
        requestQuota(connection)
    }

    /// Retry just this row. Keep its login, previous reading and alert baseline.
    func retryQuota(_ id: PlanID) {
        guard let connection = plans[id], connection.provider.origin == .live else { return }
        requestQuota(connection)
        updateOverview()
    }

    /// Completion belongs to the connection that started this request. An
    /// inactive provider can update its own row, never the focused detail.
    func requestQuota(_ connection: PlanConnection) {
        guard connection.task == nil else { return }
        let session = connection.ledger
        let generation = session.generation
        connection.failure = nil
        connection.task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if session.generation == generation {
                    connection.task = nil
                    updateStatus()
                    if meteringPlans && running { updatePlanDial() }
                    updateOverview()
                    scene.tips()
                }
            }
            do {
                let value = try await session.fetch([.plans])
                guard generation == session.generation, plans[connection.id] === connection else { return }
                let warning = connection.alert.observe(
                    value, threshold: connection.automatic ? prefs.lowQuota : 0)
                if plans.active === connection {
                    if showingOverview { latest = value } else { receivePlan(value) }
                }
                if let warning { connection.pendingWarning = warning }
                deliverQuotaWarnings()
            } catch {
                guard generation == session.generation, plans[connection.id] === connection else { return }
                fail(error as? PlanError ?? .unavailable, on: connection)
            }
        }
        updateStatus()
    }

    private func receivePlan(_ value: UsageSnapshot) {
        latest = value
        guard visible, !finishing, scene.paper?.body.taxi != true else { return }
        if case .loading = scene.paper?.body {
            present(value)
        } else if !scene.busy && scene.state != .torn && scene.paper != nil && daily == nil {
            present(value, feed: false)
        } else if scene.paper?.id == daily?.id && daily != nil {
            pendingSnapshot = value
            settled()
        }
    }

    /// Keep background warnings on their menu rows until the panel can
    /// present them without changing the user's selected receipt.
    func deliverQuotaWarnings() {
        guard !scene.busy, dialogDepth == 0, menuDepth == 0, !updates.installing else { return }
        for connection in plans.all {
            guard let warning = connection.pendingWarning else { continue }
            guard prefs.lowQuota > 0, let value = connection.ledger.valid,
                let current = value.windows.first(where: { $0.id == warning.id }),
                current.resetsAt == warning.resetsAt, current.descriptor == warning.descriptor,
                let fraction = current.fraction, fraction >= 1 - Decimal(prefs.lowQuota) / 100
            else {
                connection.pendingWarning = nil
                continue
            }
            if !visible {
                guard plans.active === connection else { continue }
                reveal(true)
                isAutomatic = true
                if showingOverview { updateOverview(open: true) } else { present(value) }
                scheduleHide()
            }
            guard scene.message.isEmpty else { return }
            connection.pendingWarning = nil
            let prefix = plans.all.count > 1 ? connection.id.title : current.title
            scene.toast(prefix + " · " + L10n.text("剩余 ", "Left ") + current.left, true)
            return
        }
    }

    private func fail(_ error: PlanError, on connection: PlanConnection) {
        let transient = error == .unavailable || error == .timedOut
        if !transient || connection.ledger.valid == nil { connection.ledger.cached = nil }
        connection.pendingWarning = nil
        connection.failure = error
        if showingOverview {
            if plans.active === connection { latest = nil }
            updateStatus()
            return
        }
        guard plans.active === connection else {
            updateStatus()
            return
        }
        latest = nil
        pendingSnapshot = nil
        daily = nil
        if !scene.busy, !finishing, scene.paper != nil, scene.paper?.body.taxi != true {
            scene.load(visible ? planErrorPaper() : nil, feed: false)
        }
        updateStatus()
    }

    func planErrorPaper() -> Paper {
        let message =
            planFailure?.message
            ?? (manualQuota
                ? L10n.text("点击读取 Antigravity 额度", "Click to read Antigravity limits")
                : PlanError.unavailable.message)
        return Paper(.error(message), prefs.items, prefs.roll)
    }
}
