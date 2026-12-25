import Foundation
import Testing

@testable import ReceiptCore

private let noon = Date(timeIntervalSince1970: 1_735_732_800)  // 2025-01-01 12:00 UTC
private let utc = calendar(TimeZone(secondsFromGMT: 0)!)

private func sessionDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func codexRow(_ time: String, _ total: Int, _ last: Int) -> String {
    """
    {"timestamp":"\(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\(total)},"last_token_usage":{"total_tokens":\(last)}}}}
    """
}

private func dshRow(_ seq: Int, _ tokens: Int) -> String {
    """
    {"type":"assistant/message","time":1735731000000,"seq":\(seq),"data":{"message":{"id":"test-\(seq)","source":{"kind":"model","model":"deepseek/v4","provider":"vercel-ai-gateway"}},"usage":{"totalTokens":\(tokens)},"stream":[{"type":"chunk","chunk":{"type":"usage","usage":{"totalTokens":\(tokens)}}}]}}
    """
}

@Test func oneGatewayAcrossTwoAgents() async throws {
    let root = try sessionDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let today = codexRow("2025-01-01T00:03:02.200Z", 150, 50)
    let log = [
        #"{"type":"session_meta","payload":{"model_provider":"vercel"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-5"}}"#,
        codexRow("2024-12-31T23:59:00Z", 100, 100), today,
        codexRow("2025-01-01T00:05:00Z", 150, 50),
        #"{"type":"turn_context","payload":{"model":"deepseek/v4"}}"#,
        codexRow("2025-01-01T01:00:00Z", 170, 20),
    ].joined(separator: "\n")
    try Data(log.utf8).write(to: root.appendingPathComponent("rollout-a.jsonl"))
    try Data(log.utf8).write(to: root.appendingPathComponent("rollout-b.jsonl"))
    try Data(dshRow(0, 750).utf8).write(to: root.appendingPathComponent("session.v3.jsonl"))
    let repeated = dshRow(2, 30)
    try Data((repeated + "\n" + repeated).utf8).write(to: root.appendingPathComponent("session.v4.jsonl"))
    let reader = AgentLogReader(folders: [.codex: root, .dsh: root])
    let activity = try await reader.read(now: noon, calendar: utc)
    #expect(activity.issues.isEmpty)
    #expect(activity.tokens == 100)
    #expect(activity.hours[0] == 50)
    #expect(activity.hours[1] == 20)
    #expect(activity.hours[11] == 30)
    #expect(activity.groups(by: .agent).map(\.tokens) == [70, 30])
    #expect(activity.groups(by: .model).map(\.tokens) == [50, 50])
    let gateway = try #require(activity.groups(by: .provider).first)
    #expect(gateway.name == "Vercel AI Gateway")
    #expect(gateway.tokens == 100)
    #expect(gateway.entries.count == 3)
    for grouping in AgentGrouping.allCases {
        #expect(activity.groups(by: grouping).reduce(Int64(0)) { $0 + $1.tokens } == activity.tokens)
    }
    let cached = try await reader.read(now: noon, calendar: utc)
    #expect(cached == activity)
    let tomorrow = try await reader.read(now: noon.addingTimeInterval(86400), calendar: utc)
    #expect(tomorrow.tokens == 0)
    #expect(tomorrow.issues == [.codex: .noUsage, .dsh: .noUsage])
}

@Test func partialUsageIsNotInvented() throws {
    var decoder = AgentEventDecoder()
    let row = codexRow("2025-01-01T00:03:02.200Z", 1200, 15)
    let firstEvent = decoder.decode(Data(row.utf8), from: .codex)
    let first = try #require(firstEvent)
    #expect(first.tokens == 15)
    #expect(first.route?.model == nil && first.route?.provider == nil)
    let limited = AgentActivity.Route(.codex, model: "https://example.org", provider: "sk-secret")
    #expect(limited == first.route)
    let stream = """
        {"type":"assistant/attempt","seq":0,"time":1735731000000,"data":{"stream":[
        {"type":"chunk","chunk":{"type":"usage","usage":{"totalTokens":2}}},
        {"type":"chunk","chunk":{"type":"usage","usage":{"inputTokens":10,"outputTokens":5,"reasoningTokens":3,"cacheReadTokens":4,"cacheWriteTokens":1}}}
        ]}}
        """
    let attemptEvent = decoder.decode(Data(stream.utf8), from: .dsh)
    let attempt = try #require(attemptEvent)
    #expect(attempt.tokens == 20)
    let bad =
        #"{"type":"assistant/message","seq":1,"time":1,"data":{"usage":{"inputTokens":9223372036854775807,"outputTokens":1}}}"#
    #expect(decoder.decode(Data(bad.utf8), from: .dsh) == nil)
    #expect(decoder.incomplete)
}

@Test func logSelectionAndRefresh() async throws {
    let folder = try sessionDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let ignored = folder.appendingPathComponent("unrelated.jsonl")
    try Data(dshRow(1, 300).utf8).write(to: ignored)
    try FileManager.default.createSymbolicLink(
        at: folder.appendingPathComponent("session.v4.jsonl"), withDestinationURL: ignored)
    let reader = AgentLogReader(folders: [.dsh: folder, .codex: folder.appendingPathComponent("missing")])
    let initial = try await reader.read(now: noon, calendar: utc)
    #expect(initial.tokens == 0)
    #expect(initial.issues == [.dsh: .noUsage, .codex: .missingDirectory])
    let log = folder.appendingPathComponent("session.jsonl")
    try Data(dshRow(2, 5).utf8).write(to: log)
    let updated = try await reader.read(now: noon, calendar: utc)
    #expect(updated.tokens == 5)
    try Data((dshRow(2, 5) + "\n" + dshRow(3, 15) + "\n" + #"{"type":"assistant/"#).utf8).write(to: log)
    let partial = try await reader.read(now: noon, calendar: utc)
    #expect(partial.tokens == 20 && partial.issues[.dsh] == .partial)
}

// Single-segment frame with one final raw block (RFC 8878). dsh appends
// independent frames, so a decoder that stops after the first loses usage.
private func zstdFrame(_ line: String) -> Data {
    let data = Data((line + "\n").utf8)
    let block = data.count << 3 | 1
    let size = data.count - 256
    return Data([
        0x28, 0xb5, 0x2f, 0xfd, 0x60, UInt8(size & 255), UInt8(size >> 8),
        UInt8(block & 255), UInt8((block >> 8) & 255), 0,
    ]) + data
}

@Test func multipleDshFrames() async throws {
    let folder = try sessionDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = folder.appendingPathComponent("session.v4.jsonl.zstd")
    try (zstdFrame(dshRow(0, 14)) + zstdFrame(dshRow(1, 7))).write(to: log)
    let reader = AgentLogReader(folders: [.dsh: folder])
    let result = try await reader.read(now: noon, calendar: utc)
    if result.issues[.dsh] == .needsZstd {
        #expect(result.tokens == 0)
    } else {
        #expect(result.issues.isEmpty)
        #expect(result.tokens == 21)
    }
}

@Test func incrementalUsageTracksAppendsAndReplacement() async throws {
    let folder = try sessionDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = folder.appendingPathComponent("rollout-active.jsonl")
    let header = """
        {"type":"session_meta","payload":{"model_provider":"vercel"}}
        {"type":"turn_context","payload":{"model":"gpt-5"}}
        """
    let first = codexRow("2025-01-01T00:00:01Z", 100, 30)
    try Data((header + "\n" + first + "\n").utf8).write(to: log)
    let reader = AgentLogReader(folders: [.codex: folder])
    let original = try await reader.read(now: noon, calendar: utc)
    #expect(original.tokens == 30)
    let handle = try FileHandle(forWritingTo: log)
    try handle.seekToEnd()
    let lastOnly = """
        {"timestamp":"2025-01-01T00:03:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":20}}}}
        """
    let next = codexRow("2025-01-01T01:00:00Z", 130, 10)
    let padding = String(repeating: " ", count: 65500)
    try handle.write(contentsOf: Data((padding + lastOnly + "\n" + next + "\n").utf8))
    try handle.close()
    let appended = try await reader.read(now: noon, calendar: utc)
    #expect(appended.tokens == 60)
    #expect(appended.groups(by: .provider).map(\.name) == ["Vercel AI Gateway"])
    let replacement = padding + padding + codexRow("2025-01-01T01:20:00Z", 2, 2)
    try Data(replacement.utf8).write(to: log, options: .atomic)
    let replaced = try await reader.read(now: noon, calendar: utc)
    #expect(replaced.tokens == 2)
    #expect(replaced.routes.keys.first?.provider == nil)
}

@Test func groupingNeverAddsAccountOrMissingUsage() {
    var report = AgentActivity(readAt: noon)
    let route = AgentActivity.Route(.codex, model: "gpt-5", provider: "custom")
    report.add(42, to: route, hour: 0)
    report.add(Int64.max, to: route, hour: 1)
    report.add(1, to: route, hour: 24)
    #expect(report.tokens == 42 && report.issues[.codex] == .partial)
    #expect(report.groups(by: .provider).first?.name == "custom")
    #expect(report.hours.reduce(0, +) == 42)
}

@Test func modelPairsPreserveHoursAndSeparateRoutes() throws {
    var report = AgentActivity(readAt: noon)
    report.add(20, to: .init(.codex, model: "deepseek/v4", provider: "vercel"), hour: 1)
    report.add(50, to: .init(.codex, model: "deepseek/v4", provider: "deepseek"), hour: 3)
    report.add(10, to: .init(.codex, model: "gpt-5", provider: "openai"), hour: 3)
    report.add(30, to: .init(.dsh, model: "deepseek/v4", provider: "vercel-ai-gateway"), hour: 1)
    let codex = try #require(report.groups(by: .agent).first)
    #expect(codex.name == "Codex" && codex.tokens == 80)
    #expect(codex.usage.hours[1] == 20 && codex.usage.hours[3] == 60)
    let model = try #require(codex.entries.first)
    #expect(model.model == "deepseek/v4" && model.usage.tokens == 70)
    #expect(model.usage.hours[1] == 20 && model.usage.hours[3] == 50)
    #expect(model.providers == ["DeepSeek", "Vercel AI Gateway"])
    #expect(report.groups(by: .model).first?.tokens == 100)
    let gateway = try #require(report.groups(by: .provider).first { $0.name == "Vercel AI Gateway" })
    #expect(gateway.tokens == 50 && gateway.entries.count == 2)
    for grouping in AgentGrouping.allCases {
        let groups = report.groups(by: grouping)
        for hour in 0..<24 {
            #expect(groups.reduce(Int64(0)) { $0 + $1.usage.hours[hour] } == report.hours[hour])
        }
    }
}

@Test func fourteenDayTelemetryTracksCacheAndAutonomy() async throws {
    let root = try sessionDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let log = [
        #"{"type":"session_meta","payload":{"model_provider":"openai"}}"#,
        #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#,
        #"{"timestamp":"2024-12-22T01:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000},"last_token_usage":{"total_tokens":1000,"input_tokens":950,"cached_input_tokens":900,"output_tokens":50,"reasoning_output_tokens":10}}}}"#,
        #"{"timestamp":"2024-12-28T01:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1500},"last_token_usage":{"total_tokens":500,"input_tokens":480,"cached_input_tokens":450,"output_tokens":20,"reasoning_output_tokens":5}}}}"#,
        #"{"timestamp":"2024-12-28T01:01:00Z","type":"response_item","payload":{"type":"function_call","name":"exec"}}"#,
        #"{"timestamp":"2024-12-28T01:02:00Z","type":"event_msg","payload":{"type":"task_complete"}}"#,
        #"{"timestamp":"2024-12-28T01:03:00Z","type":"compacted"}"#,
    ].joined(separator: "\n")
    try Data(log.utf8).write(to: root.appendingPathComponent("rollout-hist.jsonl"))
    let reader = AgentLogReader(folders: [.codex: root])
    let activity = try await reader.read(now: noon, calendar: utc)
    // Today (2025-01-01) has zero usage, while 7d/14d telemetry retains real history.
    #expect(activity.tokens == 0)
    #expect(activity.issues[.codex] == .noUsage)
    #expect(activity.history.days14.count == 14)
    #expect(activity.history.activeDays14 == 2)
    #expect(activity.history.tokens14d == 1500)
    #expect(activity.history.tokens7d == 500)
    #expect(activity.history.input7d == 480)
    #expect(activity.history.cached7d == 450)
    #expect(activity.history.output7d == 20)
    #expect(activity.history.reasoning7d == 5)
    #expect(activity.history.cacheHitRate == 450.0 / 480.0)
    #expect(activity.history.tasksCompleted == 1)
    #expect(activity.history.toolCalls == 1)
    #expect(activity.history.compactions == 1)
    #expect(activity.history.peakHour?.hour == 1)
    #expect(activity.history.nightShare == 1.0)
    #expect(activity.history.groups7d(by: .agent).first?.tokens == 500)
}
