import Foundation

struct UsageLimit: Identifiable, Equatable {
    let id: String
    let title: String
    /// Percent used, 0 to 100.
    let utilization: Double
    let resetsAt: Date?
    /// Length of the limit window, when we know it.
    let window: TimeInterval?

    /// Readings pulled from log files go stale. Once the reset time has passed, the window
    /// has rolled over, so the honest reading is zero with nothing running.
    func normalized(at now: Date) -> UsageLimit {
        guard let resetsAt, resetsAt <= now else { return self }
        return UsageLimit(id: id, title: title, utilization: 0, resetsAt: nil, window: window)
    }
}

struct ExtraUsage: Equatable {
    let isEnabled: Bool
    let monthlyLimit: Double?
    let usedCredits: Double?
    let utilization: Double?
}

struct UsageSnapshot: Equatable {
    let limits: [UsageLimit]
    let extra: ExtraUsage?
    let fetchedAt: Date

    var session: UsageLimit? { limits.first { $0.id == "five_hour" } }
    var weekly: UsageLimit? { limits.first { $0.id == "seven_day" } }
}

enum UsageParser {
    static let fiveHours: TimeInterval = 5 * 3_600
    static let sevenDays: TimeInterval = 7 * 86_400

    private static let knownTitles: [String: String] = [
        "five_hour": "Current session",
        "seven_day": "Weekly, all models",
        "seven_day_oauth_apps": "Weekly, connected apps",
    ]

    /// The usage endpoint is undocumented, so this reads it loosely: any top-level object
    /// with a utilization number is a limit, and the newer `limits` array is read too.
    static func parse(_ data: Data, fetchedAt: Date = Date()) -> UsageSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var limits: [UsageLimit] = []

        for (key, value) in root {
            guard key != "extra_usage", let bucket = value as? [String: Any],
                  let used = number(bucket["utilization"]) else { continue }
            limits.append(UsageLimit(
                id: key,
                title: title(forKey: key),
                utilization: used,
                resetsAt: DateParser.parse(bucket["resets_at"]),
                window: window(forKey: key)
            ))
        }

        if let entries = root["limits"] as? [[String: Any]] {
            for (index, entry) in entries.enumerated() {
                guard let used = number(entry["percent"]) ?? number(entry["utilization"]) else { continue }
                let scope = entry["scope"] as? [String: Any]
                let model = (scope?["model"] as? String) ?? (entry["model"] as? String)
                let group = entry["group"] as? String
                let id: String
                let title: String
                if let model {
                    id = "model:" + model
                    title = "Weekly, " + Format.modelName(model)
                } else if let group {
                    id = group
                    title = self.title(forKey: group)
                } else {
                    id = "limit:\(index)"
                    title = "Limit \(index + 1)"
                }
                guard !limits.contains(where: { $0.id == id }) else { continue }
                // Model limits are weekly in the Claude apps, so that's the fallback.
                let window = group.flatMap { self.window(forKey: $0) } ?? (model != nil ? sevenDays : nil)
                limits.append(UsageLimit(
                    id: id,
                    title: title,
                    utilization: used,
                    resetsAt: DateParser.parse(entry["resets_at"]),
                    window: window
                ))
            }
        }

        limits.sort { rank($0.id) == rank($1.id) ? $0.title < $1.title : rank($0.id) < rank($1.id) }

        var extra: ExtraUsage?
        if let e = root["extra_usage"] as? [String: Any] {
            extra = ExtraUsage(
                isEnabled: (e["is_enabled"] as? Bool) ?? false,
                monthlyLimit: number(e["monthly_limit"]),
                usedCredits: number(e["used_credits"]),
                utilization: number(e["utilization"])
            )
        }
        return UsageSnapshot(limits: limits, extra: extra, fetchedAt: fetchedAt)
    }

    static func title(forKey key: String) -> String {
        if let known = knownTitles[key] { return known }
        let lower = key.lowercased()
        for prefix in ["seven_day_", "weekly_"] where lower.hasPrefix(prefix) {
            return "Weekly, " + pretty(String(lower.dropFirst(prefix.count)))
        }
        for prefix in ["five_hour_", "session_"] where lower.hasPrefix(prefix) {
            return "Session, " + pretty(String(lower.dropFirst(prefix.count)))
        }
        return pretty(lower)
    }

    static func window(forKey key: String) -> TimeInterval? {
        let lower = key.lowercased()
        if lower.contains("five_hour") || lower.contains("session") { return fiveHours }
        if lower.contains("seven_day") || lower.contains("week") { return sevenDays }
        return nil
    }

    private static func pretty(_ snake: String) -> String {
        snake.split(separator: "_").map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined(separator: " ")
    }

    private static func rank(_ id: String) -> Int {
        if id == "five_hour" { return 0 }
        if id == "seven_day" { return 1 }
        if id.hasPrefix("model:") { return 2 }
        return 3
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }
}
