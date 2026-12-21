import Foundation

/// A menu request and a print request for the same instant share their common fields.
/// The generation prevents a late reply from a previous provider reaching a new session.
package actor Readings {
    private struct Key: Hashable {
        let scope: Scope
        let at: Date
        let generation: UUID?
    }

    private struct Flight {
        let id = UUID()
        let fields: Set<Field>
        let task: Task<UsageSnapshot, Error>
    }

    private var inFlight = [Key: Flight]()

    package init() {}

    package func get(_ query: Query, _ provider: any UsageProvider, generation: UUID? = nil) async throws
        -> UsageSnapshot
    {
        guard query.scope.providerID == provider.id else { throw UsageError.identity }
        let key = Key(scope: query.scope, at: query.at, generation: generation)
        let previous = inFlight[key]
        let requested = query.fields.intersection(provider.capabilities)
        let missing = requested.subtracting(previous?.fields ?? [])
        if let previous, missing.isEmpty { return try await previous.task.value }

        let fields = requested.union(previous?.fields ?? [])
        let task = Task {
            let part = try await provider.snapshot(Query(query.scope, query.at, missing))
            guard part.scope == query.scope, part.at == query.at else { throw UsageError.identity }
            guard let previous else { return part }
            let base = try await previous.task.value
            guard base.revision == part.revision, base.zoneID == part.zoneID, base.plan == part.plan else {
                throw UsageError.invalid
            }
            return base.adding(part, fields: missing, capabilities: provider.capabilities)
        }
        let flight = Flight(fields: fields, task: task)
        inFlight[key] = flight
        defer { if inFlight[key]?.id == flight.id { inFlight[key] = nil } }
        return try await task.value
    }
}

extension UsageSnapshot {
    fileprivate func adding(_ other: Self, fields: Set<Field>, capabilities: Set<Field>) -> Self {
        var result = self
        for field in fields {
            result.freshness[field] = other.freshness[field]
            switch field {
            case .today:
                result.day = other.day
                result.extraDay = other.extraDay
            case .month:
                result.month = other.month
                result.extraMonth = other.extraMonth
            case .plans: result.windows = other.windows
            case .addOns: result.extraLeft = other.extraLeft
            case .tools: result.tools = other.tools
            case .activity:
                result.tokens = other.tokens
                result.completed = other.completed
            case .hours: result.hours = other.hours
            case .days: result.days = other.days
            case .months: result.months = other.months
            }
        }
        result.fetchedAt = max(fetchedAt, other.fetchedAt)
        result.complete = capabilities.isSubset(of: result.freshness.keys)
        return result
    }
}
