import Foundation

/// Account calendar dates have no time zone. Keep them independent of the
/// local clock, monetary charts and the rolling limits on the same receipt.
package struct AccountActivity: Codable, Equatable, Sendable {
    package struct Day: Codable, Equatable, Sendable {
        package let date: String
        package let tokens: Int64?
    }

    package let days: [Day]

    private struct Response: Decodable {
        struct Result: Decodable {
            struct Bucket: Decodable {
                let startDate: String
                let tokens: Int64
            }
            let dailyUsageBuckets: [Bucket]
        }
        let result: Result
    }

    /// End at the latest reported date. A missing bucket has no known value,
    /// even if the two surrounding calendar days are present.
    package init?(codexReply: Data) {
        guard codexReply.count <= PlanProvider.byteLimit,
            let reply = try? JSONDecoder().decode(Response.self, from: codexReply)
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        var readings = [String: Int64]()
        for bucket in reply.result.dailyUsageBuckets {
            let key = bucket.startDate
            guard key.utf8.count == 10, bucket.tokens >= 0, readings[key] == nil,
                let date = formatter.date(from: key), formatter.string(from: date) == key
            else { return nil }
            readings[key] = bucket.tokens
        }
        guard let last = readings.keys.max(), let end = formatter.date(from: last) else { return nil }
        days = (-6...0).map { offset in
            let key = formatter.string(from: end.addingTimeInterval(Double(offset) * 86_400))
            return Day(date: key, tokens: readings[key])
        }
    }
}
