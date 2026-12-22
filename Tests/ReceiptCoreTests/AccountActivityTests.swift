import Foundation
import Testing

@testable import ReceiptCore

private func history(_ buckets: String) -> Data {
    Data(#"{"result":{"dailyUsageBuckets":[\#(buckets)]}}"#.utf8)
}

@Test func accountWeekUsesReportedDatesAndPreservesGaps() throws {
    let reply = history(
        """
        {"startDate":"2024-03-01","tokens":0},
        {"startDate":"2024-02-23","tokens":9000},
        {"startDate":"2024-02-28","tokens":4321}
        """)
    let week = try #require(AccountActivity(codexReply: reply))
    #expect(week.days.count == 7)
    #expect(week.days.first?.date == "2024-02-24")
    #expect(week.days[5].date == "2024-02-29")
    #expect(week.days.map(\.tokens) == [nil, nil, nil, nil, 4321, nil, 0])
}

@Test(arguments: [
    "", #"{"startDate":"2025-02-29","tokens":5}"#,
    #"{"startDate":"2026-4-03","tokens":8}"#,
    #"{"startDate":"2026-04-03","tokens":-1}"#,
    #"{"startDate":"2026-04-03","tokens":0},{"startDate":"2026-04-03","tokens":7}"#,
    #"{"startDate":"2026-04-03","tokens":null}"#,
])
func malformedHistoryDoesNotMakeAChart(_ buckets: String) {
    #expect(AccountActivity(codexReply: history(buckets)) == nil)
}

@Test func accountActivityIsOptionalAndSeparateFromBilling() async throws {
    let valid = history(#"{"startDate":"2026-04-03","tokens":42}"#)
    let unsupported = Data(#"{"id":2,"error":{"code":-32601}}"#.utf8)
    for reply in [valid, unsupported, nil] {
        let provider = PlanProvider(
            .codex, origin: .live,
            report: { _ in
                (Data(#"{"rateLimits":{"primary":{"usedPercent":76}}}"#.utf8), reply)
            })
        let value = try await provider.snapshot(Query(provider.scope, golden))
        #expect(value.focus?.fraction == 0.76)
        #expect(value.day == nil && value.month == nil && value.tokens == nil)
        #expect(value.accountActivity?.days.last?.tokens == (reply == valid ? 42 : nil))
    }
    let other = PlanProvider(
        .vercel, origin: .live,
        report: { _ in
            (Data(#"{"token_pass":{"remaining":"4.50","window":null}}"#.utf8), valid)
        })
    let value = try await other.snapshot(Query(other.scope, golden))
    #expect(value.accountActivity == nil)
}
