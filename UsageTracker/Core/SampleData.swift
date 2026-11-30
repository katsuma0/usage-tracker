import Foundation

/// Made-up numbers for trying the app without any AI tool installed. Also what App Review
/// sees, since their test Mac won't have your logs on it.
enum SampleData {
    static func states(now: Date) -> [ProviderState] {
        func limit(_ id: String, _ title: String, used: Double, hoursLeft: Double, window: TimeInterval) -> UsageLimit {
            UsageLimit(id: id, title: title, utilization: used,
                       resetsAt: now.addingTimeInterval(hoursLeft * 3_600), window: window)
        }
        func entry(_ provider: ProviderID, _ model: String, hoursAgo: Double, _ counts: TokenCounts) -> TokenEntry {
            TokenEntry(provider: provider, key: "sample|\(provider.rawValue)|\(model)|\(hoursAgo)",
                       timestamp: now.addingTimeInterval(-hoursAgo * 3_600), model: model, counts: counts)
        }
        let session = UsageParser.fiveHours
        let week = UsageParser.sevenDays

        var claude = ProviderState(id: .claude, access: .granted)
        claude.plan = "max"
        claude.limits = [
            limit("five_hour", "Current session", used: 58, hoursLeft: 2, window: session),
            limit("seven_day", "Weekly, all models", used: 31, hoursLeft: 72, window: week),
        ]
        claude.entries = [
            entry(.claude, "claude-opus-4-1", hoursAgo: 1, TokenCounts(input: 4_200, output: 38_500, cacheWrite: 310_000, cacheRead: 2_450_000)),
            entry(.claude, "claude-sonnet-4-5", hoursAgo: 3, TokenCounts(input: 2_900, output: 21_000, cacheWrite: 120_000, cacheRead: 940_000)),
            entry(.claude, "claude-sonnet-4-5", hoursAgo: 30, TokenCounts(input: 9_800, output: 74_000, cacheWrite: 510_000, cacheRead: 6_300_000)),
        ]

        var codex = ProviderState(id: .codex, access: .granted)
        codex.plan = "plus"
        codex.limits = [
            limit("codex_primary", "Current session", used: 24, hoursLeft: 4, window: session),
            limit("codex_secondary", "Weekly", used: 88, hoursLeft: 40, window: week),
        ]
        codex.entries = [
            entry(.codex, "gpt-5.1-codex", hoursAgo: 0.5, TokenCounts(input: 61_000, output: 9_400, cacheWrite: 0, cacheRead: 380_000)),
            entry(.codex, "gpt-5.1-codex", hoursAgo: 50, TokenCounts(input: 240_000, output: 52_000, cacheWrite: 0, cacheRead: 1_900_000)),
        ]

        var gemini = ProviderState(id: .gemini, access: .granted)
        gemini.entries = [
            entry(.gemini, "gemini-3-pro", hoursAgo: 2, TokenCounts(input: 88_000, output: 6_100, cacheWrite: 0, cacheRead: 140_000)),
        ]
        gemini.limits = [
            limit("gemini_budget", "Weekly token budget", used: 47, hoursLeft: 84, window: week),
        ]
        return [claude, codex, gemini]
    }
}
