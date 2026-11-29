import Foundation

struct TokenCounts: Equatable {
    var input = 0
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
    /// Message id plus request id. One response spans several log lines that share it.
    let key: String
    let timestamp: Date
    let model: String
    let counts: TokenCounts
}

struct TokenSummary: Equatable {
    struct ModelRow: Equatable, Identifiable {
        let model: String
        let counts: TokenCounts
        let messages: Int
        var id: String { model }
    }

    let counts: TokenCounts
    let messages: Int
    let models: [ModelRow]

    static let empty = TokenSummary(counts: TokenCounts(), messages: 0, models: [])

    static func make(from entries: [TokenEntry], since start: Date, until end: Date = .distantFuture) -> TokenSummary {
        var total = TokenCounts()
        var messages = 0
        var perModel: [String: (TokenCounts, Int)] = [:]
        for entry in entries where entry.timestamp >= start && entry.timestamp <= end {
            total = total + entry.counts
            messages += 1
            let current = perModel[entry.model] ?? (TokenCounts(), 0)
            perModel[entry.model] = (current.0 + entry.counts, current.1 + 1)
        }
        let rows = perModel
            .map { ModelRow(model: $0.key, counts: $0.value.0, messages: $0.value.1) }
            .sorted { $0.counts.total == $1.counts.total ? $0.model < $1.model : $0.counts.total > $1.counts.total }
        return TokenSummary(counts: total, messages: messages, models: rows)
    }
}

enum TokenLogParser {
    private static let needle = Data("\"usage\"".utf8)

    static func parseLine(_ line: Data) -> TokenEntry? {
        guard line.range(of: needle) != nil,
              let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              (root["type"] as? String) == "assistant",
              let message = root["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let timestamp = DateParser.parse(root["timestamp"]) else { return nil }
        let model = (message["model"] as? String) ?? "unknown"
        guard model != "<synthetic>" else { return nil }
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let counts = TokenCounts(
            input: int("input_tokens"),
            output: int("output_tokens"),
            cacheWrite: int("cache_creation_input_tokens"),
            cacheRead: int("cache_read_input_tokens")
        )
        let messageID = (message["id"] as? String) ?? (root["uuid"] as? String) ?? UUID().uuidString
        let requestID = (root["requestId"] as? String) ?? ""
        return TokenEntry(key: messageID + "|" + requestID, timestamp: timestamp, model: model, counts: counts)
    }

    /// Parses a whole .jsonl file. Later lines win for the same response, because the
    /// early streaming lines carry partial output counts.
    static func entries(in data: Data) -> [TokenEntry] {
        var byKey: [String: TokenEntry] = [:]
        var order: [String] = []
        for line in data.split(separator: 0x0A) {
            guard let entry = parseLine(Data(line)) else { continue }
            if byKey[entry.key] == nil { order.append(entry.key) }
            byKey[entry.key] = entry
        }
        return order.compactMap { byKey[$0] }
    }
}

/// Walks Claude Code's local transcripts and keeps a per-file cache so each pass only
/// re-reads files that changed.
actor TokenLogScanner {
    private struct Cached {
        let modified: Date
        let size: Int
        let entries: [TokenEntry]
    }

    private var cache: [String: Cached] = [:]
    private let roots: [URL]

    init(roots: [URL]? = nil) {
        if let roots {
            self.roots = roots
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            var found: [URL] = []
            if let custom = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
                for part in custom.split(separator: ",") {
                    found.append(URL(fileURLWithPath: String(part)).appendingPathComponent("projects"))
                }
            }
            found.append(home.appendingPathComponent(".claude/projects"))
            found.append(home.appendingPathComponent(".config/claude/projects"))
            self.roots = found
        }
    }

    func scan(since cutoff: Date) -> [TokenEntry] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        var seen: Set<String> = []
        var merged: [String: TokenEntry] = [:]

        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate,
                      modified >= cutoff else { continue }
                let path = url.path
                let size = values.fileSize ?? 0
                seen.insert(path)

                let entries: [TokenEntry]
                if let hit = cache[path], hit.modified == modified, hit.size == size {
                    entries = hit.entries
                } else if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                    entries = TokenLogParser.entries(in: data)
                    cache[path] = Cached(modified: modified, size: size, entries: entries)
                } else {
                    continue
                }
                for entry in entries where entry.timestamp >= cutoff {
                    merged[entry.key] = entry
                }
            }
        }
        cache = cache.filter { seen.contains($0.key) }
        return merged.values.sorted { $0.timestamp < $1.timestamp }
    }
}
