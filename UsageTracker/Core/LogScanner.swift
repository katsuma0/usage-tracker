import Foundation

struct ScanResult: Equatable {
    var entries: [TokenEntry] = []
    /// The newest reading of each limit the tool wrote into its logs.
    var limits: [UsageLimit] = []
    var plan: String?
}

extension ProviderID {
    /// Where the logs sit inside the tool's folder.
    func logRoots(in folder: URL) -> [URL] {
        switch self {
        case .claude: return [folder.appendingPathComponent("projects")]
        case .codex: return [folder.appendingPathComponent("sessions"), folder.appendingPathComponent("archived_sessions")]
        case .gemini: return [folder.appendingPathComponent("tmp")]
        }
    }

    func isLogFile(_ url: URL) -> Bool {
        let ext = url.pathExtension
        switch self {
        case .claude:
            return ext == "jsonl"
        case .codex:
            return ext == "jsonl" && url.lastPathComponent.hasPrefix("rollout-")
        case .gemini:
            return (ext == "jsonl" || ext == "json") && url.pathComponents.contains("chats")
        }
    }

    func parseLog(_ data: Data, at url: URL) -> ParsedLog {
        switch self {
        case .claude: return ClaudeLogParser.parse(data)
        case .codex: return CodexLogParser.parse(data)
        case .gemini: return GeminiLogParser.parse(data, isLegacyDocument: url.pathExtension == "json")
        }
    }
}

/// Walks a provider's log folder and keeps a per-file cache, so each pass only re-reads
/// the files that changed.
actor LogScanner {
    private struct Cached {
        let provider: ProviderID
        let modified: Date
        let size: Int
        let log: ParsedLog
    }

    private var cache: [String: Cached] = [:]

    func scan(_ provider: ProviderID, folder: URL, since cutoff: Date) -> ScanResult {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        var seen: Set<String> = []
        var merged: [String: TokenEntry] = [:]
        var readings: [String: LimitReading] = [:]
        var plan: (name: String, at: Date)?

        for root in provider.logRoots(in: folder) {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in walker where provider.isLogFile(url) {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate,
                      modified >= cutoff else { continue }
                let path = url.path
                let size = values.fileSize ?? 0
                seen.insert(path)

                let log: ParsedLog
                if let hit = cache[path], hit.modified == modified, hit.size == size {
                    log = hit.log
                } else if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                    log = provider.parseLog(data, at: url)
                    cache[path] = Cached(provider: provider, modified: modified, size: size, log: log)
                } else {
                    continue
                }

                for entry in log.entries where entry.timestamp >= cutoff {
                    merged[entry.key] = entry
                }
                for reading in log.limits {
                    if let current = readings[reading.limit.id], current.observedAt >= reading.observedAt { continue }
                    readings[reading.limit.id] = reading
                }
                if let name = log.plan, modified >= (plan?.at ?? .distantPast) {
                    plan = (name, modified)
                }
            }
        }
        cache = cache.filter { $0.value.provider != provider || seen.contains($0.key) }
        return ScanResult(
            entries: merged.values.sorted { $0.timestamp < $1.timestamp },
            limits: readings.values.map(\.limit).sorted { ($0.window ?? .infinity) < ($1.window ?? .infinity) },
            plan: plan?.name
        )
    }
}
