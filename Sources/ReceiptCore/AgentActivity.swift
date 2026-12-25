import Foundation

/// Clients produce requests. A provider identifies the reported route, never
/// a subscription, credential or billing decision.
package enum LocalAgent: String, CaseIterable, Codable, Sendable {
    case codex, dsh

    package var title: String { self == .codex ? "Codex" : "dsh" }

    package var sessions: URL {
        let variable = self == .codex ? "CODEX_HOME" : "DSH_HOME"
        let home =
            ProcessInfo.processInfo.environment[variable].flatMap {
                $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil
            } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("." + rawValue)
        return home.appendingPathComponent("sessions", isDirectory: true)
    }
}

package enum AgentGrouping: String, CaseIterable, Codable, Sendable {
    case agent, model, provider

    package var title: String {
        switch self {
        case .agent: return L10n.text("按 Agent", "By agent")
        case .model: return L10n.text("按模型", "By model")
        case .provider: return L10n.text("按服务商 / 网关", "By provider / gateway")
        }
    }
}

package struct AgentActivity: Equatable, Sendable {
    package enum Issue: Equatable, Sendable {
        case missingDirectory, noUsage, partial, needsZstd
    }

    package struct Route: Hashable, Sendable {
        package let agent: LocalAgent
        package let model: String?
        package let provider: String?

        package init(_ agent: LocalAgent, model: String?, provider: String?) {
            self.agent = agent
            self.model = Self.identifier(model)
            switch Self.identifier(provider)?.lowercased() {
            case "vercel", "vercel-ai-gateway": self.provider = "Vercel AI Gateway"
            case "openai": self.provider = "OpenAI"
            case "deepseek": self.provider = "DeepSeek"
            default: self.provider = Self.identifier(provider)
            }
        }

        // Only display identifiers. Exclude URLs, whitespace and secrets
        // accidentally configured in place of provider or model IDs.
        private static func identifier(_ value: String?) -> String? {
            guard let value, (1...100).contains(value.utf8.count),
                !value.hasPrefix("sk-"), !value.hasPrefix("vck_"),
                value.range(of: #"^[A-Za-z0-9_][-A-Za-z0-9_./:@+]*$"#, options: .regularExpression) != nil,
                !value.contains("://")
            else { return nil }
            return value
        }

        package func label(_ grouping: AgentGrouping) -> String {
            switch grouping {
            case .agent: return agent.title
            case .model: return model ?? L10n.text("模型未知", "Unknown model")
            case .provider: return provider ?? L10n.text("服务商未知", "Unknown provider")
            }
        }

    }

    /// A model may be used through several providers by the same agent.
    /// Keep the route on the original counters so regrouping is lossless.
    package struct Series: Equatable, Sendable {
        package private(set) var tokens: Int64 = 0
        package private(set) var hours = [Int64](repeating: 0, count: 24)

        mutating func add(_ count: Int64, hour: Int) {
            tokens += count
            hours[hour] += count
        }

        mutating func merge(_ other: Series) {
            tokens += other.tokens
            for i in hours.indices { hours[i] += other.hours[i] }
        }
    }

    package struct ModelUsage {
        package let agent: LocalAgent
        package let model: String?
        package let providers: [String]
        package let usage: Series

        package func title(_ grouping: AgentGrouping) -> String {
            let name = model ?? L10n.text("模型未知", "Unknown model")
            switch grouping {
            case .agent: return name
            case .model: return agent.title
            case .provider: return agent.title + " · " + name
            }
        }
    }

    package struct Group {
        package let name: String
        package let usage: Series
        package let entries: [ModelUsage]
        package var tokens: Int64 { usage.tokens }
    }

    package struct DayBucket: Equatable, Sendable {
        package let date: String
        package var tokens: Int64

        package init(date: String, tokens: Int64 = 0) {
            self.date = date
            self.tokens = tokens
        }
    }

    package struct Telemetry: Equatable, Sendable {
        package var tokens7d: Int64 = 0
        package var tokens14d: Int64 = 0
        package var input7d: Int64 = 0
        package var cached7d: Int64 = 0
        package var output7d: Int64 = 0
        package var reasoning7d: Int64 = 0
        package var routes7d = [Route: Series]()
        package var days14 = [DayBucket]()
        package var hours7d = [Int64](repeating: 0, count: 24)
        package var tasksCompleted = 0
        package var toolCalls = 0
        package var compactions = 0

        package init() {}

        package var activeDays14: Int { days14.filter { $0.tokens > 0 }.count }

        package var cacheHitRate: Double? {
            guard input7d > 0, cached7d > 0 else { return nil }
            return min(1, Double(cached7d) / Double(input7d))
        }

        package var nightShare: Double? {
            guard tokens7d > 0 else { return nil }
            let nightHours = [0, 1, 2, 3, 20, 21, 22, 23]
            let total = nightHours.reduce(Int64(0)) { $0 + hours7d[$1] }
            guard total > 0 else { return nil }
            return min(1, Double(total) / Double(tokens7d))
        }

        package var peakHour: (hour: Int, tokens: Int64)? {
            guard let best = hours7d.enumerated().max(by: { $0.element < $1.element }), best.element > 0
            else {
                return nil
            }
            return (best.offset, best.element)
        }

        package var peakDay14: DayBucket? {
            guard let best = days14.max(by: { $0.tokens < $1.tokens }), best.tokens > 0 else { return nil }
            return best
        }

        package func groups7d(by grouping: AgentGrouping) -> [Group] {
            AgentActivity.buildGroups(from: routes7d, by: grouping)
        }
    }

    package let readAt: Date
    private var total = Series()
    package var tokens: Int64 { total.tokens }
    package var hours: [Int64] { total.hours }
    package private(set) var routes = [Route: Series]()
    package internal(set) var issues = [LocalAgent: Issue]()
    package var history = Telemetry()

    package init(readAt: Date) { self.readAt = readAt }

    package mutating func add(_ count: Int64, to route: Route, hour: Int) {
        guard hours.indices.contains(hour), count > 0, count <= Int64.max - tokens else {
            issues[route.agent] = .partial
            return
        }
        total.add(count, hour: hour)
        routes[route, default: Series()].add(count, hour: hour)
    }

    package mutating func addHistory(
        _ count: Int64,
        to route: Route,
        dayIndex: Int,
        hour: Int,
        inWeek: Bool,
        input: Int64 = 0,
        cached: Int64 = 0,
        output: Int64 = 0,
        reasoning: Int64 = 0
    ) {
        guard count > 0 else { return }
        if history.days14.indices.contains(dayIndex), count <= Int64.max - history.days14[dayIndex].tokens {
            history.days14[dayIndex].tokens += count
        }
        if count <= Int64.max - history.tokens14d {
            history.tokens14d += count
        }
        guard inWeek, history.hours7d.indices.contains(hour) else { return }
        if count <= Int64.max - history.tokens7d {
            history.tokens7d += count
        }
        if input > 0, input <= Int64.max - history.input7d { history.input7d += input }
        if cached > 0, cached <= Int64.max - history.cached7d { history.cached7d += cached }
        if output > 0, output <= Int64.max - history.output7d { history.output7d += output }
        if reasoning > 0, reasoning <= Int64.max - history.reasoning7d { history.reasoning7d += reasoning }
        history.hours7d[hour] += count
        history.routes7d[route, default: Series()].add(count, hour: hour)
    }

    private struct Pair: Hashable {
        let agent: LocalAgent
        let model: String?
    }

    /// The same events power both levels of the receipt. Account data
    /// never enters an agent total or gets attributed to a model.
    package func groups(by grouping: AgentGrouping) -> [Group] {
        Self.buildGroups(from: routes, by: grouping)
    }

    static func buildGroups(from routes: [Route: Series], by grouping: AgentGrouping) -> [Group] {
        Dictionary(grouping: routes, by: { $0.key.label(grouping) }).map { name, items in
            var combined = Series()
            let pairs = Dictionary(grouping: items) { Pair(agent: $0.key.agent, model: $0.key.model) }
            let entries = pairs.map { pair, counters in
                var usage = Series()
                for counter in counters { usage.merge(counter.value) }
                combined.merge(usage)
                let providers = counters.map { $0.key.label(.provider) }.sorted()
                return ModelUsage(agent: pair.agent, model: pair.model, providers: providers, usage: usage)
            }.sorted {
                if $0.usage.tokens != $1.usage.tokens { return $0.usage.tokens > $1.usage.tokens }
                return $0.title(grouping) < $1.title(grouping)
            }
            return Group(name: name, usage: combined, entries: entries)
        }.sorted {
            $0.tokens != $1.tokens ? $0.tokens > $1.tokens : $0.name < $1.name
        }
    }
}
