import Foundation
import Testing

@testable import ReceiptCore

private actor RecordingProvider: UsageProvider {
    let id = "mock"
    let capabilities = Set(Field.allCases)
    private(set) var requests: [Set<Field>] = []
    private var waiting: CheckedContinuation<Void, Never>?

    func snapshot(_ query: Query) async throws -> UsageSnapshot {
        requests.append(query.fields)
        if requests.count == 1 {
            await withCheckedContinuation { waiting = $0 }
        } else {
            waiting?.resume()
            waiting = nil
        }
        return try MockProvider().read(query)
    }

    func counters(scope: Scope, from: Date, through: Date, fields: Set<Field>) async throws -> CounterSample {
        throw UsageError.unavailable
    }
}

@Test(.timeLimit(.minutes(1)))
func concurrentMenuAndPaper() async throws {
    let provider = RecordingProvider()
    let readings = Readings()
    let menu = Task { try await readings.get(Query(Scope(), golden, [.today]), provider) }
    while await provider.requests.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
    let paper = try await readings.get(Query(Scope(), golden), provider)
    let partial = try await menu.value
    #expect(!partial.complete && partial.day == paper.day)
    #expect(paper == UsageSnapshot.example)
    #expect(await provider.requests == [[.today], Set(Field.allCases).subtracting([.today])])
}

@Test func messageAndPercentageOnly() throws {
    var snapshot = UsageSnapshot.example
    snapshot.day = nil
    snapshot.month = nil
    snapshot.windows[0].used = nil
    snapshot.windows[0].limit = nil
    snapshot.windows[0].fractionUsed = 0.42
    #expect(snapshot.balance == nil && snapshot.nonMonetarySummary == "已用 42.0%")
    #expect(AlertPlan(1, 100).index(snapshot) == nil)
    var short = snapshot.windows[0]
    short.kind = .rolling
    short.limit = Measure(80, .messages)
    short.remaining = Measure(18, .messages)
    short.resetsAt = golden.addingTimeInterval(3600)
    snapshot.windows.append(short)
    #expect(snapshot.nonMonetarySummary == "剩 18 / 80 条 · 18:02 重置")
    #expect(snapshot.usage == 0.42 && snapshot.availablePlan == nil)
    let layout = Layout(snapshot, Item.normal)
    #expect(layout.rows[.day] == nil && layout.rows[.balance] != nil)
    snapshot.at = try #require(short.resetsAt)
    #expect(snapshot.messageQuota == nil)
}
