import Foundation

/// Every AI tool the app knows how to read. Adding one means a case here and a log parser.
enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case claude
    case codex
    case gemini

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        }
    }

    /// The hidden folder in your home directory where the tool keeps its data.
    var folderName: String {
        switch self {
        case .claude: return ".claude"
        case .codex: return ".codex"
        case .gemini: return ".gemini"
        }
    }

    var defaultFolder: URL {
        HomeDirectory.real.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Whether the tool's own files ever carry limit percentages.
    var reportsLimits: Bool {
        switch self {
        case .claude, .codex: return true
        case .gemini: return false
        }
    }

    /// Model name to fall back on when a log line doesn't say.
    var fallbackModel: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "gpt-5"
        case .gemini: return "gemini"
        }
    }
}

/// Everything the dashboard needs to draw one provider.
struct ProviderState: Identifiable, Equatable {
    enum Access: Equatable {
        case granted
        /// The folder exists in principle, but the app hasn't been allowed to read it.
        case needed
    }

    let id: ProviderID
    var access: Access
    var limits: [UsageLimit] = []
    var entries: [TokenEntry] = []
    var plan: String?
    var note: String?
}

enum TokenRange: String, CaseIterable, Identifiable {
    case fiveHours = "5 hours"
    case today = "Today"
    case week = "7 days"

    var id: String { rawValue }

    func start(now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .fiveHours: return now.addingTimeInterval(-5 * 3_600)
        case .today: return calendar.startOfDay(for: now)
        case .week: return now.addingTimeInterval(-7 * 86_400)
        }
    }
}

/// A limit you set yourself, for tools that won't tell you theirs.
enum BudgetLimit {
    static func make(provider: ProviderID, weeklyTokens: Int, entries: [TokenEntry],
                     now: Date, calendar: Calendar = .current) -> UsageLimit? {
        guard weeklyTokens > 0, let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return nil }
        let used = entries
            .filter { $0.provider == provider && $0.timestamp >= week.start && $0.timestamp <= now }
            .reduce(0) { $0 + $1.counts.total }
        return UsageLimit(
            id: provider.rawValue + "_budget",
            title: "Weekly token budget",
            utilization: min(999, Double(used) / Double(weeklyTokens) * 100),
            resetsAt: week.end,
            window: week.duration
        )
    }
}

enum LimitResolver {
    /// Picks the best source of limits: live account data, then the status line link,
    /// then whatever the tool wrote to its own logs. Your own budget rides along after.
    static func resolve(provider: ProviderID, live: [UsageLimit], linked: [UsageLimit], logged: [UsageLimit],
                        weeklyBudget: Int, entries: [TokenEntry], now: Date,
                        calendar: Calendar = .current) -> [UsageLimit] {
        var limits = [live, linked, logged].first { !$0.isEmpty } ?? []
        limits = limits.map { $0.normalized(at: now) }
        if let budget = BudgetLimit.make(provider: provider, weeklyTokens: weeklyBudget,
                                         entries: entries, now: now, calendar: calendar) {
            limits.append(budget)
        }
        return limits
    }

    /// The single limit worth a spot in the menu bar: a window that's running now beats
    /// one that isn't, and shorter windows beat longer ones because they expire first.
    static func headline(in states: [ProviderState], now: Date) -> (ProviderID, UsageLimit)? {
        var best: (ProviderID, UsageLimit)?
        var bestRank = Int.max
        for (index, state) in states.enumerated() {
            for limit in state.limits {
                let running = (limit.resetsAt ?? .distantPast) > now
                let short = (limit.window ?? .infinity) <= 86_400
                let rank = (running ? 0 : 100) + (short ? 0 : 10) + index
                if rank < bestRank {
                    bestRank = rank
                    best = (state.id, limit)
                }
            }
        }
        return best
    }
}
