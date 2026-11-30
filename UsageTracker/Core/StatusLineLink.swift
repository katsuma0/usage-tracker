import Foundation

/// Claude Code hands its status line command a JSON blob that includes your plan limits.
/// A one line status line setting saves that blob to a file, and this reads it back.
/// It's the documented way to see limits without touching anyone's login.
enum StatusLineLink {
    static let fileName = "usage-tracker.json"

    /// The setting to paste into ~/.claude/settings.json.
    static let settingsSnippet = """
    "statusLine": {
      "type": "command",
      "command": "tee ~/.claude/\(fileName) > /dev/null; echo 'Usage Tracker linked'"
    }
    """

    /// For people who already have a status line script: one line to add at the top of it.
    static let scriptSnippet = "input=$(cat); printf '%s' \"$input\" > ~/.claude/\(fileName)"

    static func fileURL(in claudeFolder: URL) -> URL {
        claudeFolder.appendingPathComponent(fileName)
    }

    static func parse(_ data: Data) -> [UsageLimit] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let limits = root["rate_limits"] as? [String: Any] else { return [] }
        let known: [(key: String, title: String, window: TimeInterval)] = [
            ("five_hour", "Current session", UsageParser.fiveHours),
            ("seven_day", "Weekly, all models", UsageParser.sevenDays),
        ]
        return known.compactMap { item in
            guard let bucket = limits[item.key] as? [String: Any],
                  let used = JSONLines.double(bucket["used_percentage"]) else { return nil }
            return UsageLimit(id: item.key, title: item.title, utilization: used,
                              resetsAt: DateParser.parse(bucket["resets_at"]), window: item.window)
        }
    }
}
