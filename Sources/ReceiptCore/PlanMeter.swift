import Foundation

/// Keep the opening window fixed even when another quota becomes more restrictive.
/// These are account readings, never a price for an individual task.
package struct PlanChange: Codable, Sendable {
    package enum Reading: Codable, Sendable, Equatable {
        case remaining(UsageWindow, UsageWindow)
        case missingStart, missingEnd, changedWindow
    }

    package let plan: PlanID
    package let reading: Reading

    fileprivate init(_ plan: PlanID, _ start: UsageSnapshot?, _ end: UsageSnapshot?) {
        self.plan = plan
        guard let start, let first = start.focus else {
            reading = .missingStart
            return
        }
        guard let end else {
            reading = .missingEnd
            return
        }
        guard start.scope == end.scope, start.plan == end.plan, end.at >= start.at,
            let last = end.windows.first(where: { $0.id == first.id }),
            first.descriptor == last.descriptor, first.kind == last.kind,
            first.start == last.start, first.end == last.end, first.resetsAt == last.resetsAt,
            first.valid(end.at), first.limit == last.limit,
            first.remaining?.unit == last.remaining?.unit
        else {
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
        trip.planChanges = plans.map { id in
            let first = live(opening[id], for: id).flatMap { $0.at <= trip.end ? $0 : nil }
            let last = live(closing[id], for: id).flatMap { $0.at >= trip.end ? $0 : nil }
            let change = PlanChange(id, first, last)
            if id == .codex, case .remaining = change.reading,
                let a = first?.accountActivity?.days.last, let b = last?.accountActivity?.days.last,
                a.date == b.date, let baseline = a.tokens, let final = b.tokens, final >= baseline,
                a.date == dateText(start, "yyyy-MM-dd", trip.tz),
                b.date == dateText(trip.end, "yyyy-MM-dd", trip.tz)
            {
                trip.tokens = final - baseline
            }
            return change
        }
        return trip
    }
}
