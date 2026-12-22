import Foundation
import ReceiptCore

/// The panel can outlive many queries. Only the current generation may commit a response.
@MainActor final class LedgerSession {
    var scenario = Scenario.standard
    var scope = Scope()
    var clock = MockClock()
    var threshold: Int?
    var generation = UUID()
    var cached: UsageSnapshot?
    var lastSuccess: Date?
    var lastAttempt: Date?
    var confirmed: Date?
    let reads = Readings()
    var providerFactory: (Scenario, Int?) -> any UsageProvider = { MockProvider($0, $1) }
    private(set) var source: PlanProvider?
    var provider: any UsageProvider { source ?? providerFactory(scenario, threshold) }

    func select(_ source: PlanProvider, at date: Date? = nil) {
        reset()
        self.source = source
        scope = source.scope
        scenario = .standard
        clock = MockClock(date)
        threshold = nil
    }
    var now: Date { clock.now }
    var valid: UsageSnapshot? {
        guard let cached, cached.valid(scope, now) else { return nil }
        return cached
    }

    func configure(_ target: Scenario, _ at: Date?, _ plan: AlertPlan) {
        if source != nil {
            reset()
            source = nil
            scope = Scope()
            clock = MockClock(at)
        }
        generation = UUID()
        scenario = target
        guard !target.fault else { return }
        let key = Scope(target.rawValue)
        if scope != key || at != clock.fixed {
            cached = nil
            lastSuccess = nil
            confirmed = nil
            lastAttempt = nil
        }
        scope = key
        clock = MockClock(at)
        threshold = nil
        if target == .threshold {
            threshold = Self.increment(plan) - (plan.mode == 2 ? 5 : 1)
            clock.fixed = at ?? golden
        }
        if target == .midnight && at == nil {
            clock.fixed = calendar().dateInterval(of: .month, for: now)?.end.addingTimeInterval(-10)
        }
    }

    static func increment(_ plan: AlertPlan) -> Int { plan.mode == 2 ? 500 * plan.step : 100 * plan.step }

    func advance(_ plan: AlertPlan, _ steps: Int = 1) {
        switch scenario {
        case .threshold:
            let amount = Self.increment(plan)
            threshold = ((threshold ?? 0) / amount + steps) * amount
            clock.jump(1)
        case .midnight: clock.jump(20)
        default: clock.jump(2538)
        }
    }

    func fetch(_ fields: Set<Field>) async throws -> UsageSnapshot {
        let id = generation
        // Only simulated billing requests share a whole-second cache key.
        // A live reading must retain which side of a meter boundary it fell on.
        let time =
            source != nil
            ? now : (clock.fixed ?? Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)))
        let query = Query(scope, time, fields)
        lastAttempt = time
        let value: UsageSnapshot
        do {
            if let source {
                // PlanSession coalesces requests. Keep the CLI and HTTP client
                // in this task so changing the source cancels the transport.
                value = try await source.snapshot(query)
                try Task.checkCancellation()
            } else {
                value = try await reads.get(query, provider, generation: id)
            }
        } catch UsageError.identity {
            if generation == id {
                cached = nil
                confirmed = nil
            }
            throw UsageError.identity
        }
        guard generation == id, value.valid(scope, now) else { throw CancellationError() }
        if let lastSuccess, lastSuccess > time { throw CancellationError() }
        lastSuccess = time
        if let cached, !value.complete,
            value.revision != cached.revision || (fields.contains(.plans) && value.windows != cached.windows)
        {
            confirmed = nil
        }
        if value.complete {
            confirmed = time
            if source == nil, let old = cached, old.valid(scope, time), old.revision == value.revision,
                old.windows == value.windows
            {
                cached = old
            } else {
                cached = value
            }
        }
        return value
    }

    func reset() {
        generation = UUID()
        lastAttempt = nil
        lastSuccess = nil
        confirmed = nil
        cached = nil
    }
}

extension Preferences {
    var plan: AlertPlan { AlertPlan(alert, alert == 2 ? percentage : dollars, hour) }
    var fields: Set<Field> {
        var need = Set<Field>()
        if mode == .today || mode == .both {
            need.insert(.today)
            if dayPercent { need.insert(.plans) }
        }
        if mode == .month || mode == .both { need.insert(monthPercent ? .plans : .month) }
        if alert == 1 { need.insert(.month) } else if alert == 2 { need.insert(.plans) }
        return need
    }
}
