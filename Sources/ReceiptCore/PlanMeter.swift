import Foundation

/// Pin the opening constraints. Antigravity model groups have independent limits.
/// These are account readings, never a price for an individual task.
package struct PlanChange: Codable, Sendable {
    package enum Reading: Codable, Sendable, Equatable {
        case remaining(UsageWindow, UsageWindow)
        case missingStart, missingEnd, changedWindow
    }

    package let plan: PlanID
    package let reading: Reading
    package let modelWindow: WindowDescriptor?

    fileprivate init(_ plan: PlanID, _ start: UsageSnapshot?, _ end: UsageSnapshot?, window: UsageWindow?) {
        self.plan = plan
        modelWindow = plan == .antigravity ? window?.descriptor : nil
        guard let start, let first = window else {
            reading = .missingStart
            return
        }
        guard let end else {
            reading = .missingEnd
            return
        }
        let match: UsageWindow?
        if let modelWindow {
            // agy may reorder groups or remove a disabled bucket. An array
            // index alone cannot identify a model's allowance across reads.
            let candidates = end.windows.filter { $0.descriptor == modelWindow }
            let unique = start.windows.filter { $0.descriptor == modelWindow }.count == 1
            match = unique && candidates.count == 1 ? candidates.first : nil
        } else {
            match = end.windows.first { $0.id == first.id }
        }
        guard start.scope == end.scope, start.plan == end.plan, end.at >= start.at,
            let last = match, first.descriptor == last.descriptor, first.kind == last.kind,
            first.valid(end.at), first.limit == last.limit,
            first.remaining?.unit == last.remaining?.unit
        else {
            reading = .changedWindow
            return
        }
        let samePeriod = first.start == last.start && first.end == last.end && first.resetsAt == last.resetsAt
        let activated =
            first.awaitingFirstUse == true && last.start.map { $0 >= start.at && $0 <= end.at } == true
        guard samePeriod || activated else {
            reading = .changedWindow
            return
        }
        reading = .remaining(first, last)
    }
}

extension Ride {
    package func settlePlans(
        _ plans: [PlanID], from opening: [PlanID: UsageSnapshot],
        to closing: [PlanID: UsageSnapshot], at cutoff: Date
    ) -> Trip {
        var trip = Trip(name: name, start: start, end: end ?? cutoff, total: nil)
        trip.zoneID = zoneID
        func live(_ reading: UsageSnapshot?, for id: PlanID) -> UsageSnapshot? {
            guard let reading, reading.origin == .live, reading.scope.providerID == id.rawValue,
                reading.at >= start
            else { return nil }
            return reading
        }
        trip.planChanges = plans.flatMap { id -> [PlanChange] in
            let first = live(opening[id], for: id).flatMap { $0.at <= trip.end ? $0 : nil }
            let last = live(closing[id], for: id).flatMap { $0.at >= trip.end ? $0 : nil }
            if id == .antigravity, let first, !first.windows.isEmpty {
                return first.windows.map { PlanChange(id, first, last, window: $0) }
            }
            let change = PlanChange(id, first, last, window: first?.focus)
            if id == .codex, case .remaining = change.reading,
                let a = first?.accountActivity?.days.last, let b = last?.accountActivity?.days.last,
                a.date == b.date, let baseline = a.tokens, let final = b.tokens, final >= baseline,
                a.date == dateText(start, "yyyy-MM-dd", trip.tz),
                b.date == dateText(trip.end, "yyyy-MM-dd", trip.tz)
            {
                trip.tokens = final - baseline
            }
            return [change]
        }
        return trip
    }
}
