import Foundation

/// Gemini CLI chat recordings: ~/.gemini/tmp/<project>/chats/session-*.jsonl
/// Older versions wrote one .json document per session, so both shapes are read.
enum GeminiLogParser {
    private static let needles = [Data("\"tokens\"".utf8)]

    static func parse(_ data: Data, isLegacyDocument: Bool) -> ParsedLog {
        var byKey: [String: TokenEntry] = [:]
        var order: [String] = []
        // The CLI appends a message again once its token counts arrive, so the last copy wins.
        // Rewound messages still count: you paid for them whether or not you kept them.
        func add(_ message: [String: Any]) {
            guard let entry = entry(from: message) else { return }
            if byKey[entry.key] == nil { order.append(entry.key) }
            byKey[entry.key] = entry
        }

        if isLegacyDocument {
            if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let messages = root["messages"] as? [[String: Any]] {
                messages.forEach(add)
            }
        } else {
            JSONLines.forEachObject(in: data, containing: needles, add)
        }
        return ParsedLog(entries: order.compactMap { byKey[$0] })
    }

    static func entry(from message: [String: Any]) -> TokenEntry? {
        guard (message["type"] as? String) == "gemini",
              let tokens = message["tokens"] as? [String: Any],
              let id = message["id"] as? String,
              let timestamp = DateParser.parse(message["timestamp"]) else { return nil }
        let prompt = JSONLines.int(tokens["input"])
        let cached = min(JSONLines.int(tokens["cached"]), prompt)
        let counts = TokenCounts(
            // The prompt count includes cached tokens. Tool prompt tokens are extra input.
            input: prompt - cached + JSONLines.int(tokens["tool"]),
            output: JSONLines.int(tokens["output"]) + JSONLines.int(tokens["thoughts"]),
            cacheWrite: 0,
            cacheRead: cached
        )
        guard counts.total > 0 else { return nil }
        let model = (message["model"] as? String) ?? ProviderID.gemini.fallbackModel
        return TokenEntry(provider: .gemini, key: "gemini|" + id, timestamp: timestamp, model: model, counts: counts)
    }
}
