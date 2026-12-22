import Foundation
import ReceiptCore

/// Never persist an account reading or assume a login survived a relaunch.
private struct PlanTimer: Codable {
    let start: Date
    let end: Date?
    let name: String
}

extension Machine {
    func savePlanTimer() {
        guard let ride else {
            prefsStore.removeObject(forKey: "planTimer")
            return
        }
        remember(PlanTimer(start: ride.start, end: ride.end, name: ride.name), "planTimer")
    }

    func restorePlanMeter() {
        guard let saved: PlanTimer = recall("planTimer") else { return }
        var timer = Ride(ledger.scope, saved.start, [.plans])
        timer.zoneID = TimeZone.current.identifier
        timer.name = saved.name
        timer.end = saved.end
        ride = timer
        planStart = [:]
        if saved.end != nil {
            finishMeter(resume: true)
        } else {
            syncMeter()
        }
    }

    func startPlanMeter() {
        var timer = Ride(ledger.scope, ledger.now, [.plans])
        timer.zoneID = TimeZone.current.identifier
        ride = timer
        planStart = nil
        persistRide()
        if visible && scene.paper?.body.taxi == true { back() }
        syncMeter()
        meterReads.origin = Task {
            let readings = await readPlanBoundary(at: timer.start)
            guard !Task.isCancelled, ride?.id == timer.id else { return }
            planStart = readings
            syncMeter()
        }
    }

    func finishPlanMeter(_ timer: Ride, at cutoff: Date, resume: Bool) {
        let origin = meterReads.origin
        Task {
            await origin?.value
            guard ride?.id == timer.id else { return }
            let start = planStart ?? [:]
            let finish = start.isEmpty ? [:] : await readPlanBoundary(at: cutoff)
            guard ride?.id == timer.id else { return }
            let ticket = timer.settlePlans(plans.live.map(\.id), from: start, to: finish, at: cutoff)
            completeMeter(ticket, resume: resume)
        }
    }

    /// Only pressing start or finish initiates a manual read. Reuse a concurrent
    /// request if it began after the button press, never a cached fallback.
    private func readPlanBoundary(at boundary: Date) async -> [PlanID: UsageSnapshot] {
        let sources = plans.live.filter {
            !($0.id == .vercel && $0.failure == .authentication)
                && !($0.manual && antigravitySetup != nil)
        }
        let tasks = sources.map { source in
            Task { () -> UsageSnapshot? in
                if let pending = source.task {
                    await pending.value
                }
                if (source.ledger.lastAttempt ?? .distantPast) < boundary {
                    requestQuota(source)
                    await source.task?.value
                }
                guard source.failure == nil, let value = source.ledger.valid, value.at >= boundary else {
                    return nil
                }
                return value
            }
        }
        var result = [PlanID: UsageSnapshot]()
        for (source, task) in zip(sources, tasks) {
            result[source.id] = await task.value
        }
        return result
    }

    func updatePlanDial() {
        guard let ride else { return }
        let current = plans.preferredReading
        let id = current.flatMap { PlanID(rawValue: $0.scope.providerID) }
        let name = current?.focus?.modelGroup?.shortName ?? (id == .vercel ? "Token Pass" : id?.title ?? "")
        let status: String
        if finishing {
            status = L10n.text("正在结单…", "Finishing…")
        } else if let planStart {
            status =
                planStart.isEmpty
                ? L10n.text("未读取到起点 · 仅计时", "No starting reading · Timer only")
                : L10n.text("结束时再次读取各订阅额度", "Limits will refresh at the end")
        } else {
            status = L10n.text("正在读取起始额度…", "Reading starting limits…")
        }
        scene.head.dial = Dial(
            name: ride.name, price: current?.focus?.left ?? "—",
            duration: elapsed((ride.end ?? ledger.now).timeIntervalSince(ride.start)),
            status: status, finishing: finishing,
            planLabel: name + L10n.text(" 剩余", " left"))
        scene.redrawHead()
    }
}
