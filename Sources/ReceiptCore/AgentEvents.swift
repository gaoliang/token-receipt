import Foundation

/// Decodes only usage metadata. No transcript fields, file paths or credentials
/// become part of an activity report.
struct AgentEvent {
    enum ID: Hashable {
        case codex(Date, cumulative: Int64?, last: Int64?)
        case dsh(String)
    }

    let id: ID?
    let route: AgentActivity.Route
    let time: Date
    let tokens: Int64
}

struct AgentEventDecoder {
    private let json = JSONDecoder()
    private let fractional = ISO8601DateFormatter()
    private let seconds = ISO8601DateFormatter()
    private var provider: String?
    private var model: String?
    private var cumulative: Int64?
    private var lastSequence: Int?
    private(set) var incomplete = false

    init() {
        json.keyDecodingStrategy = .convertFromSnakeCase
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    mutating func decode(_ line: Data, from agent: LocalAgent) -> AgentEvent? {
        do {
            switch agent {
            case .codex: return try codex(line)
            case .dsh: return try harness(line)
            }
        } catch {
            incomplete = true
            return nil
        }
    }

    private struct Rollout: Decodable {
        struct Payload: Decodable {
            struct Info: Decodable {
                struct Count: Decodable { let totalTokens: Int64 }
                let totalTokenUsage: Count?
                let lastTokenUsage: Count?
            }
            let type: String?
            let model: String?
            let modelProvider: String?
            let info: Info?
        }
        let type: String
        let timestamp: String?
        let payload: Payload?
    }

    // Rollouts can be very large. Reject unrelated rows before JSON decoding.
    private static let codexMarkers = ["session_meta", "turn_context", "token_count"].map { Data($0.utf8) }
    private static let dshMarker = Data("assistant/".utf8)

    private mutating func codex(_ line: Data) throws -> AgentEvent? {
        guard Self.codexMarkers.contains(where: { line.range(of: $0) != nil }) else { return nil }
        let row = try json.decode(Rollout.self, from: line)
        guard let payload = row.payload else { return nil }
        switch row.type {
        case "session_meta":
            provider = payload.modelProvider
            return nil
        case "turn_context":
            model = payload.model
            return nil
        case "event_msg" where payload.type == "token_count": break
        default: return nil
        }
        guard let info = payload.info else { return nil }
        let total = info.totalTokenUsage?.totalTokens
        let last = info.lastTokenUsage?.totalTokens
        let prior = cumulative
        if let total {
            guard total >= 0 else {
                incomplete = true
                return nil
            }
            cumulative = total
            if total == prior { return nil }  // Quota-only refresh.
        } else if last != nil {
            // A last-only report breaks the cumulative chain. Reusing the
            // older baseline on the next event would charge this call twice.
            cumulative = nil
        }
        guard let stamp = row.timestamp, let time = fractional.date(from: stamp) ?? seconds.date(from: stamp)
        else {
            incomplete = true
            return nil
        }
        // A fork may begin with inherited totals. Never charge its entire
        // starting balance to the first model or to the current day.
        let tokens: Int64
        if let prior, let total, total > prior {
            tokens = total - prior
        } else if let last, last >= 0 {
            tokens = last
        } else {
            incomplete = true
            return nil
        }
        guard tokens > 0 else { return nil }
        return AgentEvent(
            id: .codex(time, cumulative: total, last: last),
            route: .init(.codex, model: model, provider: provider), time: time, tokens: tokens)
    }

    private struct Harness: Decodable {
        struct Source: Decodable {
            let provider: String?
            let model: String?
        }
        struct Message: Decodable {
            let id: String?
            let source: Source?
        }
        struct Usage: Decodable {
            let totalTokens: Int64?
            let inputTokens: Int64?
            let outputTokens: Int64?
            let cacheReadTokens: Int64?
            let cacheWriteTokens: Int64?

            // dsh reports disjoint prompt components. Reasoning is already
            // included in outputTokens.
            var tokens: Int64? {
                guard let inputTokens, let outputTokens else {
                    return totalTokens.flatMap { $0 >= 0 ? $0 : nil }
                }
                let parts: [Int64] = [inputTokens, outputTokens, cacheReadTokens ?? 0, cacheWriteTokens ?? 0]
                var count: Int64 = 0
                for part in parts {
                    guard part >= 0, part <= Int64.max - count else { return nil }
                    count += part
                }
                let allKnown = cacheReadTokens != nil && cacheWriteTokens != nil
                guard let totalTokens else { return allKnown ? count : nil }
                guard totalTokens >= count, !allKnown || totalTokens == count else { return nil }
                return totalTokens
            }
        }
        struct Chunk: Decodable {
            let type: String
            let usage: Usage?
        }
        struct Frame: Decodable { let chunk: Chunk? }
        struct Body: Decodable {
            let message: Message?
            let usage: Usage?
            let stream: [Frame]?
        }
        let type: String
        let seq: Int?
        let time: Int64?
        let data: Body?
    }

    private mutating func harness(_ line: Data) throws -> AgentEvent? {
        guard line.range(of: Self.dshMarker) != nil else { return nil }
        let row = try json.decode(Harness.self, from: line)
        guard row.type == "assistant/message" || row.type == "assistant/attempt", let data = row.data
        else { return nil }
        if let seq = row.seq {
            if let lastSequence, seq <= lastSequence { return nil }
            lastSequence = seq
        }
        let usage = data.usage ?? data.stream?.last(where: { $0.chunk?.type == "usage" })?.chunk?.usage
        guard let usage else {
            if row.type == "assistant/message" { incomplete = true }
            return nil
        }
        guard let tokens = usage.tokens, let ms = row.time else {
            incomplete = true
            return nil
        }
        guard tokens > 0 else { return nil }
        let source = data.message?.source
        return AgentEvent(
            id: data.message?.id.map(AgentEvent.ID.dsh),
            route: .init(.dsh, model: source?.model, provider: source?.provider),
            time: Date(timeIntervalSince1970: Double(ms) / 1000), tokens: tokens)
    }
}
