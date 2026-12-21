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
    // Google's CLI performs a server-side refresh for each invocation.
    // Only explicit menu actions should start an Antigravity quota read.
    var manualQuota: Bool {
        ledger.source?.plan == .antigravity && ledger.source?.origin == .live
    }

    var gatewayKey: String? { ProcessInfo.processInfo.environment["AI_GATEWAY_API_KEY"] }

    func startupSource() -> PlanProvider? {
        let requested = argument("--plan").flatMap(PlanID.init(rawValue:))
        if demo || initialClock != nil || argument("--scenario") != nil {
            return requested.map(PlanProvider.sample)
        }
        let saved: String? = recall("planSource")
        guard let plan = requested ?? saved.flatMap(PlanID.init(rawValue:)) else { return nil }
        return PlanTransport.provider(plan, key: plan == .vercel ? gatewayKey : nil)
    }

    func selectPlan(_ source: PlanProvider) {
        guard ride == nil, !finishing, !scene.busy, !exporter.busy else { return }
        ledger.select(source, at: source.origin == .sample ? initialClock : nil)
        invalidatePaper()
        if !testing {
            // Never persist a response, an imported path or a pasted API key.
            if source.origin == .live && (source.plan != .vercel || gatewayKey != nil) {
                remember(source.id, "planSource")
            } else {
                prefsStore.removeObject(forKey: "planSource")
            }
        }
        refreshPlan(.manual)
    }

    func invalidatePaper() {
        planTask?.cancel()
        planTask = nil
        retryTask?.cancel()
        retryTask = nil
        planFailure = nil
        planAlert = LowQuotaAlert()
        fetching = false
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

    func showPlan() {
        if let latest, latest.valid(ledger.scope, ledger.now), planFailure == nil {
            if let daily, case .daily(let displayed, _) = daily.body, displayed.revision == latest.revision {
                scene.load(daily)
            } else {
                present(latest)
            }
            pollPlan()
        } else {
            refreshPlan(.open)
        }
    }

    func pollPlan() {
        guard let source = ledger.source, source.origin != .file, !fetching else { return }
        if manualQuota {
            if latest?.valid(ledger.scope, ledger.now) == false {
                latest = nil
                daily = nil
                planFailure = .expired
                if !scene.busy && scene.paper != nil {
                    scene.load(visible ? planErrorPaper() : nil, feed: false)
                }
                updateStatus()
            }
            return
        }
        let elapsed = ledger.now.timeIntervalSince(ledger.lastAttempt ?? .distantPast)
        let expired = latest?.valid(ledger.scope, ledger.now) == false
        if expired || elapsed >= Double(prefs.minutes) * 60 || elapsed < 0 {
            refreshPlan(.poll)
        }
    }

    func refreshPlan(_ why: Request) {
        guard ledger.source != nil else { return }
        if manualQuota {
            if antigravitySetup != nil { return }
            if why != .manual {
                if why == .open {
                    let content =
                        fetching
                        ? Content.loading
                        : .error(
                            planFailure?.message
                                ?? L10n.text("点击读取 Antigravity 额度", "Click to read Antigravity limits"))
                    scene.load(Paper(content, prefs.items, prefs.roll), feed: false)
                }
                return
            }
        }
        if ledger.source?.origin == .file, let latest {
            if !visible { reveal() }
            present(latest)
            return
        }
        if why == .manual || why == .open {
            interact()
            if !visible { reveal() }
            scene.load(Paper(.loading, prefs.items, prefs.roll), feed: false)
        }
        guard !fetching else { return }
        fetching = true
        planFailure = nil
        let generation = ledger.generation
        updateStatus()
        planTask = Task {
            guard !Task.isCancelled, generation == ledger.generation else { return }
            defer {
                if generation == ledger.generation {
                    fetching = false
                    planTask = nil
                    updateStatus()
                    scene.tips()
                }
            }
            do {
                let value = try await ledger.fetch([.plans])
                guard generation == ledger.generation else { return }
                latest = value
                let warning = planAlert.observe(value, threshold: manualQuota ? 0 : prefs.lowQuota)
                // A background read can finish after a user opens, hides, tears
                // or reopens a receipt. Only an outstanding loading sheet feeds.
                if visible, case .loading = scene.paper?.body {
                    present(value)
                } else if visible && !scene.busy && scene.state != .torn && scene.paper != nil && daily == nil
                {
                    present(value, feed: false)
                } else if visible && scene.paper?.id == daily?.id && daily != nil {
                    pendingSnapshot = value
                    settled()
                }
                if let warning, !scene.busy, dialogDepth == 0, menuDepth == 0, !updates.installing {
                    if !visible {
                        reveal(true)
                        isAutomatic = true
                        present(value)
                        scheduleHide()
                    }
                    scene.toast(warning.title + " · " + L10n.text("剩余 ", "Left ") + warning.left, true)
                }
            } catch {
                guard generation == ledger.generation else { return }
                planFailure = error as? PlanError ?? .unavailable
                latest = nil
                pendingSnapshot = nil
                daily = nil
                if !scene.busy, scene.paper != nil {
                    scene.load(visible ? planErrorPaper() : nil, feed: false)
                }
            }
        }
    }

    func planErrorPaper() -> Paper {
        Paper(.error((planFailure ?? .unavailable).message), prefs.items, prefs.roll)
    }
}
