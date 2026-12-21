import Foundation
import Testing

@testable import ReceiptCore

private func snapshot(_ plan: PlanID, _ json: String, origin: PlanOrigin = .live) async throws
    -> UsageSnapshot
{
    let source =
        origin == .file
        ? try PlanProvider(importing: plan, data: Data(json.utf8), at: golden)
        : PlanProvider(plan, origin: origin) { _ in Data(json.utf8) }
    return try await source.snapshot(Query(source.scope, golden))
}

@Test func firstSupportedLanguage() {
    #expect(Language.preferred(["fr-CA", "zh_CN", "en"]) == .simplifiedChinese)
    #expect(Language.preferred(["en-GB", "zh-Hans"]) == .english)
    #expect(Language.preferred(["es-ES"]) == .english)
}

@Test(arguments: PlanID.allCases)
func planExamplesDoNotInventBillingHistory(_ plan: PlanID) async throws {
    let provider = PlanProvider.sample(plan)
    let value = try await provider.snapshot(Query(provider.scope, golden))
    #expect(value.day == nil && value.month == nil && value.extraLeft == nil)
    #expect(value.origin == .sample && value.scope.providerID == provider.id)
    #expect(value.valid(provider.scope, golden))
    #expect(!value.valid(PlanProvider.sample(plan).scope, golden))
    #expect(value.freshness == [.plans: golden])
    let layout = Layout(value, Item.normal)
    #expect(layout.rows.isEmpty && layout.height > layout.foot)
    #expect(layout.foot == layout.table + layout.detail * Double(value.windows.count))
    switch plan {
    case .codex:
        #expect(value.focus?.fraction == 0.76)
        #expect(value.windows.last?.remaining == Measure(15, .credits))
        #expect(value.availablePlan == nil)
    case .antigravity:
        #expect(value.windows.compactMap(\.fraction) == [0.27, 0.64, 0.09, 0.20])
        #expect(value.focus?.fraction == 0.64)
    case .vercel:
        #expect(value.focus?.usdLeft == 2.75)
        #expect(value.period?.usdLeft == 12.34)
    }
}

@Test func codexUsesScopedLimitAndPreservesRestrictions() async throws {
    let result = try await snapshot(
        .codex,
        """
        {"ordinaryUsageAllowed":false,
         "rateLimits":{"primary":{"usedPercent":91}},
         "rateLimitsByLimitId":{"codex":{"planType":"plus",
           "individualLimit":{"limit":"50","used":"5"},
           "primary":{"usedPercent":5,"windowDurationMins":90},
           "secondary":{"usedPercent":38,"windowDurationMins":10080}}}}
        """)
    #expect(result.restricted == true)
    #expect(result.planStatus == "已受限")
    #expect(result.windows.count == 3 && result.windows[0].fraction == 0.05)
    #expect(result.focus?.fraction == 0.38)
    #expect(result.windows[2].remaining == Measure(45, .credits))
    #expect(result.plan == "Codex Plus")
}

@Test func unlimitedIsNotOneHundredPercent() async throws {
    let result = try await snapshot(
        .codex,
        """
        {"rateLimits":{"primary":{"usedPercent":0},"spendControlReached":true,
          "individualLimit":{"unit":"usd","limit":"unlimited","used":"1"},
          "credits":{"balance":"3","unlimited":true}}}
        """)
    #expect(result.windows.count == 1 && result.focus?.fraction == 0)
    #expect(result.restricted == true)
}

@Test func antigravityPreservesCountsUnknownAndInactiveWindows() async throws {
    let result = try await snapshot(
        .antigravity,
        """
        {"groups":[{"name":"Gemini","buckets":[
          {"window":"weekly","disabled":true,"remaining_fraction":0},
          {"window":"5h","remaining_amount":0,"reset_time":"0001-01-01T00:00:00Z"},
          {"window":"weekly","remainingFraction":null},
          {"window":"5h","remaining_fraction":0.5,"reset_time":"2000-01-01T00:00:00Z"}]}]}
        """)
    #expect(result.windows.count == 2)
    #expect(result.windows[0].left == "0")
    #expect(result.windows[0].resetsAt == nil)
    #expect(result.windows[1].left == "—")
}

@Test func gatewayUsesOnlyTheActivePass() async throws {
    let empty = try await snapshot(
        .vercel, #"{"balance":"42","token_pass":{"remaining":null,"window":null}}"#)
    #expect(empty.windows.count == 1 && empty.focus?.left == "—")
    #expect(empty.availablePlan == nil && empty.balance == nil)
    for amount in ["0.00", "1.00", "10.00", "null"] {
        let result = try await snapshot(
            .vercel,
            """
            {"balance":"999.00","total_used":"25","token_pass":{"remaining":\(amount),
            "window":{"limit":"4.00","used":1,"resets_at":"2030-12-31T00:00:00.123Z"}}}
            """)
        #expect(result.focus?.usdLeft == min(3, Decimal(string: amount) ?? 3))
        #expect(result.focus?.id == (["0.00", "1.00"].contains(amount) ? "pass-month" : "pass-window"))
        #expect(result.month == nil && result.balance == nil)
    }
    await #expect(throws: PlanError.noPass) {
        try await snapshot(.vercel, #"{"balance": "12.50","token_pass":null}"#)
    }
}

@Test func invalidIsDifferentFromUnavailable() async {
    for text in [
        #"{}"#, #"{"token_pass":{}}"#, #"{"token_pass":{"remaining":"-1"}}"#,
        #"{"token_pass":{"remaining":"3.2usd"}}"#,
    ] {
        await #expect(throws: PlanError.invalid) { try await snapshot(.vercel, text) }
    }
    await #expect(throws: PlanError.invalid) {
        try await snapshot(.codex, #"{"rateLimits":{"primary":{"usedPercent":101}}}"#)
    }
    await #expect(throws: PlanError.invalid) {
        try await snapshot(
            .antigravity,
            #"{"groups":[{"name":"test","buckets":[{"window":"5h","remaining_fraction":1.2}]}]}"#)
    }
}

@Test func snapshotsCannotMasqueradeAsLiveQuota() async throws {
    let old = #"{"rateLimits":{"primary":{"usedPercent":10,"resetsAt":1000}}}"#
    await #expect(throws: PlanError.expired) { try await snapshot(.codex, old) }
    let value = try await snapshot(.codex, old, origin: .file)
    #expect(value.planStatus == "快照")
    #expect(value.valid(value.scope, golden.addingTimeInterval(86400)))
}

@Test func importedReportSelectsOneProviderAndDropsPersonalFields() async throws {
    let data = """
        [{"provider":"antigravity","usage":{"primary":{"usedPercent":44,"windowMinutes":300}}},
         {"provider":"codex","usage":{"primary":{"usedPercent":15,"windowMinutes":300},
            "secondary":{"usedPercent":75,"windowMinutes":10080,"resetsAt":"2030-06-01T00:00:00Z"},
            "updatedAt":"2026-01-01T00:00:00Z","identity":{"accountEmail":"private@example.org"}}}]
        """
    let value = try await snapshot(.codex, data, origin: .file)
    #expect(value.windows.count == 2 && value.focus?.fraction == 0.75)
    #expect(value.reportedAt == ISO8601DateFormatter().date(from: "2026-01-01T00:00:00Z"))
    let encoded = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    #expect(!encoded.contains("private@example.org"))
    let other = try await snapshot(.antigravity, data, origin: .file)
    #expect(other.focus?.fraction == 0.44)
    await #expect(throws: PlanError.invalid) { try await snapshot(.codex, data) }
}

@Test func importedReportMustIdentifyOneAccount() async throws {
    let single = #"{"provider":"codex","usage":{"primary":{"usedPercent":0,"windowMinutes":300}}}"#
    let value = try await snapshot(.codex, single, origin: .file)
    #expect(value.windows.count == 1 && value.focus?.fraction == 0)
    await #expect(throws: PlanError.invalid) { try await snapshot(.antigravity, single, origin: .file) }
    await #expect(throws: PlanError.invalid) {
        try await snapshot(.codex, "[\(single),\(single)]", origin: .file)
    }
}

@Test func importSelectsBeforeDecodingProviderSpecificFields() async throws {
    let other =
        #"{"provider":"other","usage":{"primary":{"usedPercent":null}},"rateLimits":{"primary":{"usedPercent":1}}}"#
    let malformed =
        #"{"provider":"codex","usage":{"primary":{"usedPercent":null}},"rateLimits":{"primary":{"usedPercent":1}}}"#
    let chosen =
        #"{"provider":"codex","usage":{"primary":{"usedPercent":10},"secondary":{"usedPercent":42}}}"#
    let report = try await snapshot(.codex, "[\(other),\(chosen)]", origin: .file)
    #expect(report.focus?.fraction == 0.42)
    #expect(Set(report.windows.map(\.title)).count == 2)
    for input in [other, malformed, "[\(chosen),\(malformed)]"] {
        await #expect(throws: PlanError.invalid) { try await snapshot(.codex, input, origin: .file) }
    }
}

@Test func weeklyLimitsRemainValidUntilTheirOwnReset() async throws {
    let report = try await snapshot(
        .antigravity,
        """
        {"groups":[{"name":"Weekly","buckets":[{"window":"7d","remaining_fraction":0.8,"reset_time":"2030-01-01T00:00:00Z"}]}]}
        """)
    let reset = try #require(report.focus?.resetsAt)
    #expect(report.valid(report.scope, golden.addingTimeInterval(86400)))
    #expect(!report.valid(report.scope, reset))
}
