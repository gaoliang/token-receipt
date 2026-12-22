import Foundation
import Testing

@testable import ReceiptCore

private func meterCodex() -> PlanProvider {
    PlanProvider(.codex, origin: .live) { _ in
        Data(
            #"{"rateLimits":{"primary":{"usedPercent":76,"windowDurationMins":300},"secondary":{"usedPercent":20,"windowDurationMins":10080}}}"#
                .utf8)
    }
}

private func usage(_ tokens: Int, _ day: String = "2026-12-22") -> AccountActivity? {
    AccountActivity(
        codexReply: Data(
            #"{"result":{"dailyUsageBuckets":[{"startDate":"\#(day)","tokens":\#(tokens)}]}}"#.utf8))
}

@Test func meterUsesOpeningWindowAndIndependentAccounts() async throws {
    let codex = meterCodex()
    let pass = PlanProvider(.vercel) { _ in
        Data(#"{"token_pass":{"remaining":"8.25","window":null}}"#.utf8)
    }
    let end = golden.addingTimeInterval(120)
    var a = try await codex.snapshot(Query(codex.scope, golden))
    var b = try await codex.snapshot(Query(codex.scope, end))
    a.accountActivity = usage(100)
    b.accountActivity = usage(235)
    b.windows[0].fractionUsed = 0.78
    b.windows[1].fractionUsed = 0.90
    let first = try await pass.snapshot(Query(pass.scope, golden))
    var last = try await pass.snapshot(Query(pass.scope, end))
    last.windows[0].remaining = Measure(5)
    var ride = Ride(codex.scope, golden, [.plans])
    ride.end = end
    let trip = ride.settlePlans(
        PlanID.allCases, from: [.codex: a, .vercel: first], to: [.codex: b, .vercel: last], at: end)
    let changes = try #require(trip.planChanges)
    #expect(changes.map(\.plan) == PlanID.allCases)
    #expect(changes[0].reading == .remaining(a.windows[0], b.windows[0]))
    #expect(changes[1].reading == .missingStart)
    #expect(changes[2].reading == .remaining(first.windows[0], last.windows[0]))
    #expect(trip.tokens == 135 && trip.total == nil && trip.completed == nil)
    #expect(Layout(trip, []).table == 141)
}

@Test func meterRejectsResetMissingStaleAndReplacedReadings() async throws {
    let codex = meterCodex()
    let end = golden.addingTimeInterval(60)
    let ride = Ride(codex.scope, golden, [.plans])
    let a = try await codex.snapshot(Query(codex.scope, golden))
    func settle(_ last: UsageSnapshot?) -> PlanChange.Reading? {
        let closing = last.map { [PlanID.codex: $0] } ?? [:]
        return ride.settlePlans([.codex], from: [.codex: a], to: closing, at: end).planChanges?.first?.reading
    }
    #expect(settle(nil) == .missingEnd)
    #expect(settle(a) == .missingEnd)
    let second = meterCodex()
    let other = try await second.snapshot(Query(second.scope, end))
    #expect(settle(other) == .changedWindow)
    var b = try await codex.snapshot(Query(codex.scope, end))
    b.windows[0].resetsAt = end.addingTimeInterval(100)
    #expect(settle(b) == .changedWindow)
    b.origin = .file
    #expect(settle(b) == .missingEnd)
}

@Test func meterOmitsAmbiguousAccountDeltas() async throws {
    let codex = meterCodex()
    var a = try await codex.snapshot(Query(codex.scope, golden))
    a.accountActivity = usage(200)
    let ride = Ride(codex.scope, golden, [.plans])
    for (seconds, history) in [
        (10.0, usage(199)), (12, nil), (15, usage(300, "2026-12-21")),
        (86400, usage(350)), (86400, usage(400, "2026-12-23")),
    ] {
        let end = golden.addingTimeInterval(seconds)
        var b = try await codex.snapshot(Query(codex.scope, end))
        b.accountActivity = history
        let trip = ride.settlePlans([.codex], from: [.codex: a], to: [.codex: b], at: end)
        #expect(trip.tokens == nil && trip.total == nil)
        #expect(Layout(trip, []).table == 118)
    }
}

@Test func tripMatchesEveryModelWindowAcrossProviderReordering() async throws {
    let provider = PlanProvider(.antigravity) { date in
        let opening = """
            {"groups":[
              {"name":"A","buckets":[{"window":"5h","remaining_fraction":0.82},{"window":"weekly","remaining_fraction":0.23}]},
              {"name":"B","buckets":[{"window":"weekly","remaining_fraction":0}]}
            ]}
            """
        let closing = """
            {"groups":[
              {"name":"B","buckets":[{"window":"weekly","remaining_fraction":0}]},
              {"name":"A","buckets":[{"window":"weekly","remaining_fraction":0.21},{"window":"5h","remaining_fraction":0.78}]}
            ]}
            """
        return Data((date == golden ? opening : closing).utf8)
    }
    let end = golden.addingTimeInterval(600)
    let a = try await provider.snapshot(Query(provider.scope, golden))
    var b = try await provider.snapshot(Query(provider.scope, end))
    let ride = Ride(provider.scope, golden, [.plans])
    func settle(_ last: UsageSnapshot) throws -> [PlanChange.Reading] {
        let trip = ride.settlePlans(
            [.antigravity], from: [.antigravity: a], to: [.antigravity: last], at: end)
        return try #require(trip.planChanges).map(\.reading)
    }
    #expect(
        try settle(b) == [
            .remaining(a.windows[0], b.windows[2]),
            .remaining(a.windows[1], b.windows[1]),
            .remaining(a.windows[2], b.windows[0]),
        ])
    b.windows.removeLast()
    #expect(
        try settle(b) == [
            .changedWindow, .remaining(a.windows[1], b.windows[1]), .remaining(a.windows[2], b.windows[0]),
        ])
}

@Test func tripCanOpenAnIdleTokenPassWindow() async throws {
    let provider = PlanProvider(.vercel) { date in
        let start = Int(golden.timeIntervalSince1970) + 30
        let idle = #"{"limit":"2","used":0,"started_at":null,"resets_at":null}"#
        let active = #"{"limit":"2","used":"0.30","started_at":\#(start),"resets_at":\#(start+18000)}"#
        return Data(#"{"token_pass":{"remaining":"8","window":\#(date == golden ? idle : active)}}"#.utf8)
    }
    let end = golden.addingTimeInterval(60)
    let a = try await provider.snapshot(Query(provider.scope, golden))
    let b = try await provider.snapshot(Query(provider.scope, end))
    let trip = Ride(provider.scope, golden, [.plans]).settlePlans(
        [.vercel], from: [.vercel: a], to: [.vercel: b], at: end)
    #expect(trip.planChanges?.first?.reading == .remaining(a.windows[0], b.windows[0]))
}
