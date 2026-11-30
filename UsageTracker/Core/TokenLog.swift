import Foundation

struct TokenCounts: Equatable {
    /// Fresh input, with anything served from cache taken out.
    var input = 0
    /// Output, including reasoning tokens.
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0

    var total: Int { input + output + cacheWrite + cacheRead }

    static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output,
                    cacheWrite: a.cacheWrite + b.cacheWrite, cacheRead: a.cacheRead + b.cacheRead)
    }
}

struct TokenEntry: Equatable {
    let provider: ProviderID
    /// Unique per model response, so the same response seen twice only counts once.
    let key: String
    let timestamp: Date
    let model: String
    let counts: TokenCounts
}

struct TokenSummary: Equatable {
    struct ModelRow: Equatable, Identifiable {
        let provider: ProviderID
        let model: String
        let counts: TokenCounts
        let messages: Int
        var id: String { provider.rawValue + "|" + model }
    }

    let counts: TokenCounts
    let messages: Int
    let models: [ModelRow]

    static let empty = TokenSummary(counts: TokenCounts(), messages: 0, models: [])

    static func make(from entries: [TokenEntry], since start: Date, until end: Date = .distantFuture) -> TokenSummary {
        var total = TokenCounts()
        var messages = 0
        var perModel: [String: ModelRow] = [:]
        for entry in entries where entry.timestamp >= start && entry.timestamp <= end {
            total = total + entry.counts
            messages += 1
            let id = entry.provider.rawValue + "|" + entry.model
            let current = perModel[id]
            perModel[id] = ModelRow(
                provider: entry.provider,
                model: entry.model,
                counts: (current?.counts ?? TokenCounts()) + entry.counts,
                messages: (current?.messages ?? 0) + 1
            )
        }
        let rows = perModel.values
            .sorted { $0.counts.total == $1.counts.total ? $0.id < $1.id : $0.counts.total > $1.counts.total }
        return TokenSummary(counts: total, messages: messages, models: rows)
    }
}

/// What one log file gave up: token entries, plus any limit readings the tool wrote down.
struct ParsedLog: Equatable {
    var entries: [TokenEntry] = []
    var limits: [LimitReading] = []
    var plan: String?
}

struct LimitReading: Equatable {
    let limit: UsageLimit
    let observedAt: Date
}

enum JSONLines {
    /// Calls `body` with each line that contains one of the needles and parses as an object.
    /// The byte check comes first because these files are mostly huge lines we don't care about.
    static func forEachObject(in data: Data, containing needles: [Data], _ body: ([String: Any]) -> Void) {
        for line in data.split(separator: 0x0A) {
            guard needles.contains(where: { line.range(of: $0) != nil }),
                  let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            body(object)
        }
    }

    static func int(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? 0
    }

    static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}

/// Claude Code transcripts: ~/.claude/projects/<project>/<session>.jsonl
enum ClaudeLogParser {
    private static let needles = [Data("\"usage\"".utf8)]

    static func entry(from root: [String: Any]) -> TokenEntry? {
        guard (root["type"] as? String) == "assistant",
              let message = root["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let timestamp = DateParser.parse(root["timestamp"]) else { return nil }
        let model = (message["model"] as? String) ?? ProviderID.claude.fallbackModel
        guard model != "<synthetic>" else { return nil }
        let counts = TokenCounts(
            input: JSONLines.int(usage["input_tokens"]),
            output: JSONLines.int(usage["output_tokens"]),
            cacheWrite: JSONLines.int(usage["cache_creation_input_tokens"]),
            cacheRead: JSONLines.int(usage["cache_read_input_tokens"])
        )
        let messageID = (message["id"] as? String) ?? (root["uuid"] as? String) ?? UUID().uuidString
        let requestID = (root["requestId"] as? String) ?? ""
        return TokenEntry(provider: .claude, key: "claude|" + messageID + "|" + requestID,
                          timestamp: timestamp, model: model, counts: counts)
    }

    /// Later lines win for the same response, because the early streaming lines carry
    /// partial output counts.
    static func parse(_ data: Data) -> ParsedLog {
        var byKey: [String: TokenEntry] = [:]
        var order: [String] = []
        JSONLines.forEachObject(in: data, containing: needles) { root in
            guard let entry = entry(from: root) else { return }
            if byKey[entry.key] == nil { order.append(entry.key) }
            byKey[entry.key] = entry
        }
        return ParsedLog(entries: order.compactMap { byKey[$0] })
    }
}
