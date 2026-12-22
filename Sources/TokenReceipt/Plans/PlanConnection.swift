import Foundation
import ReceiptCore

/// One independent account per provider. Switching the receipt leaves every
/// other request, cached window and alert baseline attached to its own scope.
@MainActor final class PlanConnection {
    let provider: PlanProvider
    let ledger = LedgerSession()
    var task: Task<Void, Never>?
    var failure: PlanError?
    var alert = LowQuotaAlert()
    var pendingWarning: UsageWindow?

    init(_ provider: PlanProvider, at date: Date?) {
        self.provider = provider
        ledger.select(provider, at: provider.origin == .sample ? date : nil)
    }

    var id: PlanID { provider.plan }
    var manual: Bool { id == .antigravity && provider.origin == .live }
    var automatic: Bool { provider.origin == .live && !manual }
    var summary: String {
        let status: String
        if task != nil {
            status = L10n.text("读取中…", "Refreshing…")
        } else if let failure {
            status = failure.message
        } else if let snapshot = ledger.valid {
            status = snapshot.planStatus
        } else {
            status = L10n.text("待读取", "Not refreshed")
        }
        let label = provider.origin == .sample ? L10n.text("样例 · ", "Demo · ") : ""
        let warning = pendingWarning == nil ? "" : "⚠︎ "
        return warning + label + id.title + " · " + status
    }

    func cancel() {
        task?.cancel()
        task = nil
        ledger.reset()
        failure = nil
        pendingWarning = nil
        alert = LowQuotaAlert()
    }
}

@MainActor final class PlanConnections {
    private var sources = [PlanID: PlanConnection]()
    private(set) var active: PlanConnection?
    var all: [PlanConnection] { PlanID.allCases.compactMap { sources[$0] } }
    var live: [PlanConnection] { all.filter { $0.provider.origin == .live } }

    /// A restricted account takes precedence. Never rank unlike units
    /// (e.g. a dollar balance against a remaining percentage).
    var preferredReading: UsageSnapshot? {
        let readings = live.filter { $0.failure == nil }.compactMap { $0.ledger.valid }
        return readings.first { $0.restricted == true }
            ?? readings.first { $0.scope == active?.ledger.scope } ?? readings.first
    }

    var overview: PlanOverview {
        PlanOverview(
            rows: live.map {
                PlanOverview.Row(
                    id: $0.id, snapshot: $0.ledger.valid, failure: $0.failure, fetching: $0.task != nil)
            })
    }
    subscript(id: PlanID) -> PlanConnection? { sources[id] }

    @discardableResult
    func add(_ provider: PlanProvider, at date: Date?, focus: Bool = true) -> PlanConnection {
        let connection = PlanConnection(provider, at: date)
        sources.updateValue(connection, forKey: provider.plan)?.cancel()
        if focus || active == nil || active?.id == provider.plan { active = connection }
        return connection
    }

    func focus(_ id: PlanID) {
        if let selected = sources[id] { active = selected }
    }

    func remove(_ id: PlanID) {
        sources.removeValue(forKey: id)?.cancel()
        if active?.id == id { active = all.first }
    }

    func clear() {
        for item in all { item.cancel() }
        sources.removeAll()
        active = nil
    }

    /// An ordered list also stores which live receipt to reopen. Never store
    /// secrets, responses, file paths or demo data in the preferences.
    var restorable: [String] {
        let ordered = [active].compactMap { $0 } + all.filter { $0 !== active }
        return ordered.filter { $0.provider.origin == .live }.map { $0.id.rawValue }
    }
}
