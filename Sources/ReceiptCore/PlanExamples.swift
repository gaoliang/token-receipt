import Foundation

extension PlanProvider {
    /// Exercises the same decoders as a live read, without invoking a CLI or the network.
    package static func sample(_ plan: PlanID) -> PlanProvider {
        PlanProvider(plan, origin: .sample) { date in
            let shortReset = date.addingTimeInterval(5020)
            let weeklyReset = date.addingTimeInterval(273600)
            let iso = ISO8601DateFormatter()
            let payload: String
            switch plan {
            case .codex:
                payload = """
                    {"result":{"rateLimits":{"planType":"plus",
                     "primary":{"usedPercent":76,"windowDurationMins":300,"resetsAt":\(Int(shortReset.timeIntervalSince1970))},
                     "secondary":{"usedPercent":32,"windowDurationMins":10080,"resetsAt":\(Int(weeklyReset.timeIntervalSince1970))},
                     "credits":{"hasCredits":true,"balance":"15.00"}}}}
                    """
            case .antigravity:
                payload = """
                    {"command":{"name":"usage","data":{"groups":[
                    {"name":"Gemini Models","buckets":[
                     {"window":"5h","remaining_fraction":0.73,"reset_time":"\(iso.string(from: shortReset))"},
                     {"window":"weekly","remaining_fraction":0.36,"reset_time":"\(iso.string(from: weeklyReset))"}]},
                    {"name":"Claude and GPT models","buckets":[
                     {"window":"5h","remaining_fraction":0.91,"reset_time":"\(iso.string(from: shortReset))"},
                     {"window":"weekly","remaining_fraction":0.8,"reset_time":"\(iso.string(from: weeklyReset))"}]}]}}}
                    """
            case .vercel:
                payload = """
                    {"balance":"95.50","total_used":"4.50","token_pass":{"remaining":"12.34",
                     "resets_at":"\(iso.string(from: weeklyReset))","window":{"limit":"4.00","used":"1.25",
                     "started_at":"\(iso.string(from: shortReset.addingTimeInterval(-18000)))",
                     "resets_at":"\(iso.string(from: shortReset))"}}}
                    """
            }
            return Data(payload.utf8)
        }
    }
}
