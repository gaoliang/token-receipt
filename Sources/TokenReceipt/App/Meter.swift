import AppKit
import ReceiptCore

struct MeterRecovery: Codable {
    let version: Int
    let ride: Ride
    let clock: MockClock
    let threshold: Int?
    let scenario: Scenario
}

/// A ride may have one baseline read and at most one live refresh in flight.
@MainActor final class MeterReads {
    var origin: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var retryAfter: ContinuousClock.Instant?
    static let refreshInterval: TimeInterval = 30

    func refresh(_ request: MeterRequest, apply: @escaping (CounterSample) -> Bool) {
        let clock = ContinuousClock()
        guard refreshTask == nil, retryAfter.map({ $0 <= clock.now }) ?? true else { return }
        refreshTask = Task {
            let sample = await request.refresh()
            guard !Task.isCancelled else { return }
            refreshTask = nil
            if let sample, apply(sample) {
                retryAfter = nil
            } else {
                retryAfter = clock.now.advanced(by: .seconds(Self.refreshInterval))
            }
        }
    }

    func stopRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
        retryAfter = nil
    }

    func reset() {
        stopRefreshing()
        origin?.cancel()
        origin = nil
    }
}

extension Machine {
    func persistRide() {
        guard !testing else { return }
        if meteringPlans {
            savePlanTimer()
            return
        }
        guard let ride else {
            prefsStore.removeObject(forKey: "meter")
            return
        }
        remember(
            MeterRecovery(
                version: 1, ride: ride, clock: ledger.clock, threshold: ledger.threshold,
                scenario: ledger.scenario), "meter")
    }

    func restoreRide() {
        guard let saved: MeterRecovery = recall("meter") else { return }
        restoreRide(saved)
    }

    func restoreRide(_ saved: MeterRecovery) {
        guard saved.version == 1, saved.ride.scope.providerID == "mock" else { return }
        meterReads.reset()
        if saved.scenario.fault {
            ledger.configure(
                Scenario(rawValue: saved.ride.scope.localAccountKey) ?? .standard, saved.clock.fixed,
                prefs.plan)
        }
        ledger.configure(saved.scenario, saved.clock.fixed, prefs.plan)
        ledger.threshold = saved.threshold
        ride = saved.ride
        if ride?.scope != ledger.scope {
            ride?.frozen = TripIssue.frozen.rawValue
            ride?.end = ledger.now
        }
        if ride?.end != nil {
            finishMeter(resume: true)
        } else {
            if ride?.origin == nil { readOrigin() }
            syncMeter()
        }
    }

    func startMeter() {
        guard canMeter, ride == nil, !finishing else { return }
        meterReads.reset()
        updates.cancelAutomatic()
        interact()
        if meteringPlans {
            startPlanMeter()
            return
        }
        var fields: Set<Field> = [.today]
        if prefs.items.contains(.tools) { fields.insert(.tools) }
        if prefs.items.contains(.activity) { fields.insert(.activity) }
        ride = Ride(ledger.scope, ledger.now, fields)
        persistRide()
        syncMeter()
        readOrigin()
        if visible && scene.paper?.body.taxi == true { back() }
    }

    func readOrigin() {
        guard let r = ride else { return }
        let request = MeterRequest(ledger.provider, for: r, at: r.start)
        meterReads.origin = Task {
            let start = await request.summary()
            guard !Task.isCancelled, ride?.id == r.id else { return }
            let anchor = start ?? CounterSample(scope: r.scope, from: r.from, at: r.start, total: nil)
            ride?.origin = anchor
            ride?.last = anchor
            persistRide()
            syncMeter()
            if anchor.total == nil { scene.toast(TripIssue.missingStart.localized, true) }
            guard let start, r.fields.count > 1 else { return }
            let detail = await request.detailed(start)
            guard !Task.isCancelled, ride?.id == r.id else { return }
            ride?.origin = detail
            if ride?.last?.at == r.start { ride?.last = detail }
            persistRide()
            syncMeter()
        }
    }

    func rename(_ s: String) {
        ride?.name = s
        persistRide()
        syncMeter()
    }

    func toggleDrawer() {
        guard running else { return }
        if !visible { show() }
        let open = (scene.drawerMotion?.to ?? scene.head.drawer) == 0
        if open && ledger.now.timeIntervalSince(ride?.last?.at ?? .distantPast) > 8 { refreshMeter() }
        scene.drawer(open)
        syncMeter()
    }

    func refreshMeter() {
        guard !meteringPlans, let r = ride, running, r.scope == ledger.scope, let origin = r.origin,
            origin.total != nil || origin.tokens != nil || origin.completed != nil
        else { return }
        let time = ledger.now
        guard time > (r.last?.at ?? r.start) else { return }
        let request = MeterRequest(ledger.provider, for: r, at: time)
        meterReads.refresh(request) { [weak self] value in
            guard let self, self.running, self.ride?.id == r.id, self.ledger.scope == r.scope,
                time > (self.ride?.last?.at ?? r.start), origin.total == nil || value.total != nil
            else { return false }
            self.ride?.last = value
            self.persistRide()
            self.syncMeter()
            return true
        }
    }

    func syncMeter() {
        updateStatus()
        guard let r = ride else {
            scene.head.dial = nil
            scene.flip(false)
            scene.redrawHead()
            scene.tips()
            meterTimer?.invalidate()
            meterTimer = nil
            return
        }
        if meteringPlans {
            updatePlanDial()
        } else {
            let t = r.settle(r.last, ledger.now).localized
            let loading = L10n.text("取数中", "Loading")
            let price = r.origin == nil ? loading : money(t.total)
            let updated = r.last.map { dateText($0.at, "HH:mm:ss", t.tz) + L10n.text(" 更新", " updated") }
            let status =
                finishing
                ? L10n.text("正在结单…", "Finishing…")
                : (updated.map {
                    t.reason ?? $0 + L10n.text(" · 含同期任务，账单可能延迟", " · All tasks, bills may lag")
                }
                    ?? loading)
            scene.head.dial = Dial(
                name: r.name, price: price, duration: elapsed(t.end.timeIntervalSince(r.start)),
                tokens: countText(t.tokens), count: t.completed.map(String.init) ?? "—", status: status,
                finishing: finishing, stats: prefs.items.contains(.activity))
        }
        scene.flip(true)
        scene.redrawHead()
        scene.tips()
        if visible, running, meterTimer == nil {
            if ledger.now.timeIntervalSince(r.last?.at ?? .distantPast) > 15 { refreshMeter() }
            meterTimer = Timer.scheduledTimer(
                timeInterval: 1, target: self, selector: #selector(meterTick), userInfo: nil, repeats: true)
        }
    }

    @objc func meterTick() {
        guard running, visible, let r = ride, meteringPlans || scene.head.drawer > 0 else { return }
        scene.head.dial?.duration = elapsed(ledger.now.timeIntervalSince(r.start))
        scene.redrawHead()
        if !meteringPlans,
            ledger.now.timeIntervalSince(r.last?.at ?? .distantPast) >= MeterReads.refreshInterval
        {
            refreshMeter()
        }
    }

    func finishMeter(resume: Bool = false) {
        guard var r = ride, !finishing || resume, !scene.busy else { return }
        interact()
        scene.commit()
        r.name = ride?.name ?? r.name
        let cutoff = r.end ?? ledger.now
        r.end = cutoff
        ride = r
        persistRide()
        meterTimer?.invalidate()
        meterTimer = nil
        if !visible && !resume {
            scene.load(nil)
            reveal()
        }
        syncMeter()
        meterReads.stopRefreshing()
        if meteringPlans {
            finishPlanMeter(r, at: cutoff, resume: resume)
            return
        }
        let request = MeterRequest(ledger.provider, for: r, at: cutoff)
        let origin = meterReads.origin
        Task {
            let result: CounterSample?
            if r.frozen == nil, r.scope == ledger.scope, let end = await request.summary() {
                result = await request.detailed(end)
            } else {
                result = nil
            }
            // On a short ride the starting detail can still be in flight at the cutoff.
            await origin?.value
            guard let live = ride, live.id == r.id else { return }
            completeMeter(live.settle(result, cutoff), resume: resume)
        }
    }

    func completeMeter(_ completed: Trip, resume: Bool) {
        meterReads.reset()
        planStart = nil
        lastTrip = completed
        ride = nil
        persistRide()
        if visible && !resume {
            pendingTrip = completed
            if scene.head.drawer > 0 || scene.drawerMotion != nil {
                scene.drawer(false)
            } else {
                drawerDone()
            }
        } else {
            syncMeter()
        }
    }

    func drawerDone() {
        guard scene.head.drawer == 0, let trip = pendingTrip else { return }
        pendingTrip = nil
        syncMeter()
        if visible { printTrip(trip) }
    }

    func printTrip(_ trip: Trip) {
        interact()
        sample = false
        pendingSnapshot = nil
        if !visible { reveal() }
        scene.load(Paper(.taxi(trip), prefs.items, prefs.roll, seed ?? .random(in: .min ... .max)))
    }
}
