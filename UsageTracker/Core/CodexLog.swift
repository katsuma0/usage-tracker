import Foundation

/// Codex CLI rollouts: ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl
///
/// Codex is the generous one here. Its logs carry token counts and the plan's own
/// limit percentages, so no account access is needed at all.
enum CodexLogParser {
    private static let needles = [Data("\"token_count\"".utf8), Data("\"turn_context\"".utf8)]

    private struct Usage: Equatable {
        var input = 0
        var cached = 0
        var output = 0
        var total = 0

        init?(_ value: Any?) {
            guard let dict = value as? [String: Any] else { return nil }
            input = JSONLines.int(dict["input_tokens"])
            cached = JSONLines.int(dict["cached_input_tokens"])
            output = JSONLines.int(dict["output_tokens"])
            total = JSONLines.int(dict["total_tokens"])
        }

        func minus(_ other: Usage?) -> Usage {
            guard let other else { return self }
            var result = self
            result.input = max(0, input - other.input)
            result.cached = max(0, cached - other.cached)
            result.output = max(0, output - other.output)
            result.total = max(0, total - other.total)
            return result
        }
    }

    static func parse(_ data: Data) -> ParsedLog {
        var log = ParsedLog()
        var model = ProviderID.codex.fallbackModel
        var previousTotal: Usage?
        var latest: [String: LimitReading] = [:]

        JSONLines.forEachObject(in: data, containing: needles) { root in
            guard let payload = root["payload"] as? [String: Any] else { return }
            let type = root["type"] as? String
            if type == "turn_context" {
                if let name = payload["model"] as? String, !name.isEmpty { model = name }
                return
            }
            guard type == "event_msg", (payload["type"] as? String) == "token_count",
                  let timestamp = DateParser.parse(root["timestamp"]) else { return }

            if let limits = payload["rate_limits"] as? [String: Any] {
                if let plan = limits["plan_type"] as? String { log.plan = plan }
                for slot in ["primary", "secondary"] {
                    if let reading = reading(slot: slot, from: limits[slot], observedAt: timestamp) {
                        latest[slot] = reading
                    }
                }
            }

            // Codex repeats token_count with an unchanged running total whenever it only
            // has fresh limit numbers. Counting those again would inflate everything.
            guard let info = payload["info"] as? [String: Any],
                  let total = Usage(info["total_token_usage"]),
                  total != previousTotal else { return }
            let delta = Usage(info["last_token_usage"]) ?? total.minus(previousTotal)
            previousTotal = total

            // Cached input is counted inside input_tokens, and reasoning inside output_tokens.
            let cached = min(delta.cached, delta.input)
            let counts = TokenCounts(input: delta.input - cached, output: delta.output, cacheWrite: 0, cacheRead: cached)
            guard counts.total > 0 else { return }
            // Forked sessions replay their parent's lines, and archived copies duplicate
            // whole files. Timestamp plus running total identifies a response across all of them.
            let stamp = (root["timestamp"] as? String) ?? String(timestamp.timeIntervalSince1970)
            log.entries.append(TokenEntry(provider: .codex, key: "codex|\(stamp)|\(total.total)|\(total.output)",
                                          timestamp: timestamp, model: model, counts: counts))
        }
        log.limits = ["primary", "secondary"].compactMap { latest[$0] }
        return log
    }

    private static func reading(slot: String, from value: Any?, observedAt: Date) -> LimitReading? {
        guard let window = value as? [String: Any],
              let used = JSONLines.double(window["used_percent"]) else { return nil }
        let minutes = JSONLines.double(window["window_minutes"])
        var resetsAt: Date?
        if let epoch = JSONLines.double(window["resets_at"]), epoch > 0 {
            resetsAt = Date(timeIntervalSince1970: epoch)
        } else if let seconds = JSONLines.double(window["resets_in_seconds"]) {
            // Older Codex versions wrote a countdown instead of a timestamp.
            resetsAt = observedAt.addingTimeInterval(seconds)
        }
        let limit = UsageLimit(
            id: "codex_" + slot,
            title: title(slot: slot, minutes: minutes),
            utilization: used,
            resetsAt: resetsAt,
            window: minutes.map { $0 * 60 }
        )
        return LimitReading(limit: limit, observedAt: observedAt)
    }

    private static func title(slot: String, minutes: Double?) -> String {
        guard let minutes else { return slot == "primary" ? "Primary limit" : "Secondary limit" }
        // Codex reports 299 or 300 for five hours depending on the version, so match loosely.
        if abs(minutes - 300) <= 5 { return "Current session" }
        if abs(minutes - 10_080) <= 60 { return "Weekly" }
        return Format.duration(minutes * 60) + " window"
    }
}
