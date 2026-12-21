import Foundation
import Testing

@testable import ReceiptCore

@Test func replay() throws {
    let m = MockProvider()
    let scope = Scope()
    let a = try m.read(Query(scope, boarding))
    let b = try m.read(Query(scope, golden))
    #expect(a.day == 24.28 && a.month == 267.27)
    #expect(a.tokens == 11_584_032 && a.completed == 26)
    #expect(b.day == 27.55 && b.month == 270.54)
    #expect(b.extraDay == 2.54 && b.extraMonth == 10.54)
    #expect(b.balance == 279.46 && b.usage == 0.52)
    #expect(b.tools!.map { money($0.day, false) } == ["17.82", "6.85", "2.05", "0.83"])
    #expect(b.tools!.map { money($0.month, false) } == ["182.84", "56.42", "21.86", "9.42"])
    #expect(
        b.hours.compactMap { $0.value }.map { $0 * 100 } == [
            53, 18, 0, 0, 0, 18, 0, 18, 107, 251, 393, 322, 90, 143, 286, 465, 358, 233,
        ])
    #expect(b.days.compactMap { $0.value }.reduce(0, +) == 270.54)
    #expect(b.months.compactMap { $0.value }.map { $0 * 100 } == [8621, 17555, 13435, 35900, 28871, 27054])
    var ride = Ride(scope, boarding, Set(Field.allCases))
    ride.origin = try m.sample(scope, ride.from, boarding)
    let end = try m.sample(scope, ride.from, golden)
    let trip = ride.settle(end, golden)
    #expect(trip.total == 3.27)
    #expect(trip.tools!.map { money($0.day, false) } == ["2.16", "1.11"])
    #expect(trip.tokens == 1_280_000 && trip.completed == 12)
    #expect(elapsed(trip.end.timeIntervalSince(trip.start)) == "42:18")
    let midnight = ISO8601DateFormatter().date(from: "2026-12-31T23:59:50+08:00")!
    let next = midnight.addingTimeInterval(20)
    var cross = Ride(scope, midnight, [])
    cross.origin = try m.sample(scope, cross.from, midnight)
    let snapshot = try m.read(Query(scope, next))
    #expect(snapshot.day == snapshot.month)
    var counter = try m.sample(scope, cross.from, next)
    counter.period = "reset"
    let receipt = cross.settle(counter, next)
    #expect(receipt.total != nil && receipt.tokens == nil && receipt.countReason != nil)
    counter.scope = Scope("other")
    #expect(cross.settle(counter, next).total == nil)
    let leap = try m.read(Query(scope, ISO8601DateFormatter().date(from: "2024-02-29T02:00:00Z")!))
    #expect(leap.days.count == 29)
}
@Test func thresholds() throws {
    var a = Alerts()
    var s = UsageSnapshot.example
    let plan = AlertPlan(2, 10)
    for (amount, expected) in [
        (120.0, false), (149.95, false), (165, true), (285, true), (175, false), (255, false),
    ] {
        s.windows[0].used = Measure(Decimal(amount))
        let reason = a.evaluate(s, plan, boarding, commit: false)
        #expect((reason != nil) == expected)
        #expect(a.evaluate(s, plan, boarding, commit: true) == reason)
    }
    #expect(a.evaluate(s, AlertPlan(2, 10, 17), boarding, commit: true) == "每日定时小票")
    #expect(a.evaluate(s, AlertPlan(2, 10, 17), boarding, commit: true) == nil)
    s.windows[0].end = boarding
    #expect(plan.index(s) == nil)
    #expect(Mark.general.count == 15)
    var book = MarkBook()
    s.at = golden.addingTimeInterval(172800)
    s.day = 100
    let opts: Set<Item> = [.day, .footer]
    #expect(book.take(s, opts, { _ in 0 }).code == "V 50")
    var copy = try JSONDecoder().decode(MarkBook.self, from: JSONEncoder().encode(book))
    #expect(copy.take(s, opts, { _ in 0 }).code == "100-0")
    #expect(copy.take(s, opts, { _ in 0 }).code == "TR 01")
    s.scope = Scope("second")
    #expect(copy.take(s, opts, { _ in 0 }).code == "V 50")
}
@Test func windows() {
    var s = UsageSnapshot.example
    var short = s.windows[0]
    short.kind = .rolling
    short.remaining = Measure(9)
    s.windows.append(short)
    #expect(s.availablePlan == 9 && s.quota == 500)
    s.windows[0].start = boarding
    #expect(s.time! < 0.01)
    s.windows[0].limit = nil
    s.windows[0].fractionUsed = 0.42
    #expect(s.usage == 0.42 && s.quota == nil)
    s.windows[0].remaining = Measure(18, .messages)
    #expect(s.windows[0].usdLeft == nil)
    s.extraLeft = 0
    #expect(Layout(s, Item.normal).detail == 0)
    #expect(money(nil) == "—" && money(0) == "$0.00" && money(0.001) == "<$0.01")
    #expect(countText(999999) == "1M")
    #expect(money(999950, compact: true) == "$1.0M")
    #expect(sanitized(String(repeating: "👩‍👩‍👦", count: 17)).count == 17)
}

@Test func frozenRideAndMissingCounters() throws {
    let scope = Scope()
    let source = MockProvider()
    var ride = Ride(scope, boarding, Set(Field.allCases))
    ride.end = golden
    var last = try source.sample(scope, ride.from, golden)
    #expect(ride.settle(last, golden).total == nil)
    ride.origin = try source.sample(scope, ride.from, boarding)
    last.tools?.removeLast()
    let recovered = try JSONDecoder().decode(Ride.self, from: JSONEncoder().encode(ride))
    let trip = recovered.settle(last, golden.addingTimeInterval(600))
    #expect(trip.end == golden && trip.total == 3.27 && trip.tools == nil)
    last.total = 0
    #expect(recovered.settle(last, golden).total == nil)
    last.total = ride.origin?.total
    #expect(recovered.settle(last, golden).total == 0)
}

@Test func exclusiveToolMarksAndBounds() throws {
    var s = UsageSnapshot.example
    s.day = 10
    for (name, code) in [
        ("Pixel Owl", "OWL"), ("code-finch", "SOLO"), ("Ink_Fox", "INK"), ("Note Bee", "BUZZ"),
        ("Fifth", "VIP"),
    ] {
        s.tools = [Tool(name, 9, nil), Tool("Other", 1, nil)]
        #expect(!Mark.matching(s, Item.normal).contains { $0.code == code })
        s.tools = [Tool(name, 9.01, nil), Tool("Other", 0.99, nil)]
        #expect(Mark.matching(s, Item.normal).contains { $0.code == code })
        #expect(!Mark.matching(s, Item.normal.subtracting([.tools])).contains { $0.code == code })
    }
    s.tools = [Tool("unknown", 10, nil)]
    #expect(!Mark.matching(s, Item.normal).contains { $0.code == "VIP" })
    s.windows[0].used = Measure(149.95)
    #expect(AlertPlan(2, 10).index(s) == 2)
    s.windows[0].used = Measure(150)
    #expect(AlertPlan(2, 10).index(s) == 3)
    #expect(!s.valid(Scope("other"), s.at))
    #expect(!s.valid(s.scope, s.at.addingTimeInterval(86400)))
}

@Test func firstMonthAndFollowingCycle() throws {
    let m = MockProvider()
    var first = UsageSnapshot.example
    first.windows[0].start = boarding
    first.windows[0].limit = Measure(50)
    #expect(first.time! < 0.01)
    let next = try m.read(Query(first.scope, try #require(first.windows.first?.end)))
    #expect(next.time == 0 && next.quota == 500 && next.day == 0)
    #expect(next.hours.dropFirst().allSatisfy { $0 == .future })
    #expect(Bucket.missing("未入账").value == nil && Bucket.amount(0).value == 0)
}

@Test func replayUsesProviderWallTimeAndClosesFinishedHours() throws {
    let utc = try #require(TimeZone(secondsFromGMT: 0))
    let source = MockProvider(.standard, nil, utc)
    let fields: Set<Field> = [.today, .hours]
    let morning = try source.read(Query(Scope(), golden, fields))
    #expect(morning.hours[16] == .future)
    #expect(morning.hours.compactMap(\.value).reduce(0, +) == morning.day)

    let six = try #require(calendar(utc).date(bySettingHour: 18, minute: 0, second: 0, of: golden))
    let first = try source.read(Query(Scope(), six, fields))
    let next = try source.read(Query(Scope(), six.addingTimeInterval(180), fields))
    #expect(first.hours[17] == next.hours[17])
    #expect(first.hours[18] == .amount(0))
    #expect(next.hours[18] == .amount(0.12))
}

@Test func directCounterRangeExcludesUsageBeforeBoarding() throws {
    let source = MockProvider()
    let sample = try source.sample(Scope(), boarding, golden)
    #expect(sample.total == 3.27)
    #expect(sample.tokens == 1_280_000 && sample.completed == 12)
    #expect(try source.sample(Scope(), boarding, boarding).total == 0)
    for invalid in [-1, Int.max] {
        let bad = MockProvider(.threshold, invalid)
        #expect(throws: UsageError.self) { try bad.read(Query(Scope(), golden)) }
        #expect(throws: UsageError.self) { try bad.sample(Scope(), boarding, golden) }
    }
}

@Test func dailyReminderUsesLocalTimeAndOnlyCommitsWhenPrinted() throws {
    var alerts = Alerts()
    let scope = Scope()
    let plan = AlertPlan(0, 10, 17)
    let snapshot = UsageSnapshot.example
    let utc = try #require(TimeZone(secondsFromGMT: 0))
    #expect(!alerts.dailyDue(scope, plan, boarding, golden, utc))
    #expect(!alerts.dailyDue(scope, plan, golden, golden, zone))
    #expect(!alerts.dailyDue(scope, AlertPlan(0, 10, 24), boarding, golden, zone))
    #expect(alerts.evaluate(snapshot, plan, boarding, commit: false) != nil)
    #expect(alerts.dailyDue(scope, plan, boarding, golden, zone))
    #expect(alerts.evaluate(snapshot, plan, boarding, commit: true) != nil)
    let restored = try JSONDecoder().decode(Alerts.self, from: JSONEncoder().encode(alerts))
    #expect(!restored.dailyDue(scope, plan, boarding, golden, zone))
    #expect(restored.dailyDue(Scope("other"), plan, boarding, golden, zone))
    #expect(restored.dailyDue(scope, plan, golden, golden.addingTimeInterval(86400), zone))
}

@Test func percentageReminderTracksTheProviderBillingCycle() throws {
    var alerts = Alerts()
    var snapshot = UsageSnapshot.example
    let plan = AlertPlan(2, 10)
    let nextMonth = try #require(calendar().dateInterval(of: .month, for: golden)?.end)
    let reset = nextMonth.addingTimeInterval(5 * 86400)
    snapshot.windows[0].start = boarding
    snapshot.windows[0].end = reset
    snapshot.windows[0].resetsAt = reset
    snapshot.windows[0].used = Measure(299, .messages)
    snapshot.windows[0].limit = Measure(1000, .messages)
    #expect(plan.index(snapshot) == 2)
    #expect(alerts.evaluate(snapshot, plan, boarding, commit: true) == nil)
    snapshot.windows[0].used = nil
    snapshot.windows[0].limit = nil
    snapshot.windows[0].fractionUsed = 0.3
    #expect(alerts.evaluate(snapshot, plan, boarding, commit: true) != nil)
    snapshot.at = nextMonth
    #expect(alerts.evaluate(snapshot, plan, boarding, commit: true) == nil)
    snapshot.at = reset
    snapshot.windows[0].start = reset
    snapshot.windows[0].end = nil
    snapshot.windows[0].resetsAt = nil
    snapshot.windows[0].fractionUsed = 0.1
    #expect(alerts.evaluate(snapshot, plan, boarding, commit: true) != nil)
}

@Test func settlementRejectsStaleCutoffsAndKeepsIndependentCounters() throws {
    var ride = Ride(Scope(), boarding, [.today, .activity])
    let start = CounterSample(from: ride.from, at: boarding, total: nil, tokens: 10, completed: 3)
    var sample = CounterSample(from: ride.from, at: golden, total: nil, tokens: 90, completed: 1)
    ride.origin = start
    ride.end = golden
    let unpriced = ride.settle(sample, golden)
    #expect(unpriced.total == nil && unpriced.tokens == 80)
    #expect(unpriced.completed == nil && unpriced.countReason != nil)
    ride.origin?.total = 1
    sample.total = 3
    sample.tokens = -1
    sample.completed = 4
    let priced = ride.settle(sample, golden)
    #expect(priced.total == 2 && priced.tokens == nil && priced.completed == 1)
    sample.at = golden.addingTimeInterval(-1)
    #expect(!ride.accepts(sample, at: golden))
    let stale = ride.settle(sample, golden)
    #expect(stale.total == nil && stale.completed == nil)
}

@Test func optionalDetailCannotReplaceTheBillingAnchor() throws {
    let start = CounterSample(from: boarding, at: golden, total: 5, period: "monthly")
    var detail = start
    detail.tokens = 123
    #expect(start.addingDetails(detail).tokens == 123)
    detail.period = "other"
    #expect(start.addingDetails(detail).tokens == nil)
    detail.period = start.period
    detail.scope = Scope("other")
    #expect(start.addingDetails(detail).tokens == nil)
    detail.scope = start.scope
    detail.from = golden
    #expect(start.addingDetails(detail).tokens == nil)
    detail.from = boarding
    detail.at = boarding
    #expect(start.addingDetails(detail).tokens == nil)
    detail.at = golden
    detail.total = 8
    #expect(start.addingDetails(detail).tokens == nil)
}

private struct DelayedCounters: UsageProvider {
    let id = "mock"
    let capabilities: Set<Field> = [.today, .activity]
    let delaySummary: Bool

    func snapshot(_ query: Query) async throws -> UsageSnapshot { throw UsageError.unavailable }

    func counters(scope: Scope, from: Date, through: Date, fields: Set<Field>) async throws -> CounterSample {
        if delaySummary || fields.contains(.activity) {
            try await Task.sleep(for: .seconds(2))
        }
        return CounterSample(scope: scope, from: from, at: through, total: 3)
    }
}

@Test func meterDeadlineAlsoCoversTheSummary() async throws {
    let ride = Ride(Scope(), boarding, [.today, .activity])
    let slow = MeterRequest(
        DelayedCounters(delaySummary: true), for: ride, at: golden, timeout: .milliseconds(50))
    let missing = await slow.summary()
    #expect(missing == nil)
    let partial = MeterRequest(
        DelayedCounters(delaySummary: false), for: ride, at: golden, timeout: .milliseconds(200))
    let summary = await partial.summary()
    let detail = await partial.detailed(try #require(summary))
    #expect(detail.total == 3 && detail.tokens == nil)
}
