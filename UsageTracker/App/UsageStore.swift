import Foundation
import SwiftUI

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var providers: [ProviderState] = []
    @Published private(set) var now = Date()
    @Published private(set) var isRefreshing = false
    @Published private(set) var hasLoaded = false

    let folders = FolderAccess()
    private let scanner = LogScanner()
    private let defaults = UserDefaults.standard
    private var loop: Task<Void, Never>?
    private var refreshQueued = false

    #if DIRECT_BUILD
    private(set) var rawLiveResponse: String?
    private var liveSnapshot: UsageSnapshot?
    private var livePlan: String?
    private var liveMessage: String?
    private var lastLiveAttempt = Date.distantPast
    private var liveBackoffUntil = Date.distantPast
    /// Anthropic rate limits this check hard, so don't make it more often than this.
    private let liveInterval: TimeInterval = 300
    #endif

    init() {
        // Unit tests host inside the app. Don't scan anything while they run.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            start()
        }
    }

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(force: false)
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
            }
        }
    }

    // MARK: Refreshing

    func refresh(force: Bool) async {
        if isRefreshing {
            refreshQueued = true
            return
        }
        isRefreshing = true
        repeat {
            refreshQueued = false
            now = Date()
            if showsSampleData {
                providers = SampleData.states(now: now).filter { isEnabled($0.id) }
            } else {
                var states: [ProviderState] = []
                for provider in ProviderID.allCases where isEnabled(provider) {
                    states.append(await load(provider, force: force))
                }
                providers = states
            }
            hasLoaded = true
        } while refreshQueued
        isRefreshing = false
    }

    private func refreshSoon() {
        Task { await refresh(force: false) }
    }

    private func load(_ provider: ProviderID, force: Bool) async -> ProviderState {
        guard let folder = folders.url(for: provider) else {
            return ProviderState(id: provider, access: .needed)
        }
        let scan = await scanner.scan(provider, folder: folder, since: now.addingTimeInterval(-8 * 86_400))
        var state = ProviderState(id: provider, access: .granted)
        state.entries = scan.entries
        state.plan = scan.plan

        var live: [UsageLimit] = []
        var linked: [UsageLimit] = []
        if provider == .claude {
            if let data = try? Data(contentsOf: StatusLineLink.fileURL(in: folder)) {
                linked = StatusLineLink.parse(data)
            }
            #if DIRECT_BUILD
            if usesClaudeLogin {
                await fetchLiveLimits(force: force)
                live = liveSnapshot?.limits ?? []
                state.plan = livePlan
                // A failed login check only matters if the status line link isn't covering for it.
                if linked.isEmpty || !live.isEmpty { state.note = liveMessage }
            }
            #endif
        }

        state.limits = LimitResolver.resolve(provider: provider, live: live, linked: linked, logged: scan.limits,
                                             weeklyBudget: weeklyBudget(provider), entries: scan.entries, now: now)
        if state.limits.isEmpty, state.note == nil {
            state.note = hint(for: provider)
        }
        return state
    }

    private func hint(for provider: ProviderID) -> String {
        switch provider {
        case .claude:
            return "Token counts only so far. Open Settings and link your status line to see live limits."
        case .codex:
            return "No limit readings in your Codex logs yet. They'll show up after your next Codex run."
        case .gemini:
            return "Gemini CLI keeps its limits to itself. Set a weekly token budget in Settings and you'll get a pace."
        }
    }

    // MARK: Settings

    func isEnabled(_ provider: ProviderID) -> Bool {
        (defaults.object(forKey: "enabled." + provider.rawValue) as? Bool) ?? true
    }

    func setEnabled(_ provider: ProviderID, _ enabled: Bool) {
        defaults.set(enabled, forKey: "enabled." + provider.rawValue)
        objectWillChange.send()
        refreshSoon()
    }

    var showsSampleData: Bool {
        defaults.bool(forKey: "sampleData")
    }

    func setShowsSampleData(_ enabled: Bool) {
        defaults.set(enabled, forKey: "sampleData")
        objectWillChange.send()
        refreshSoon()
    }

    func weeklyBudget(_ provider: ProviderID) -> Int {
        defaults.integer(forKey: "budget." + provider.rawValue)
    }

    func setWeeklyBudget(_ provider: ProviderID, _ tokens: Int) {
        defaults.set(max(0, tokens), forKey: "budget." + provider.rawValue)
        objectWillChange.send()
        refreshSoon()
    }

    func connect(_ provider: ProviderID) {
        if folders.request(provider) {
            objectWillChange.send()
            refreshSoon()
        }
    }

    func disconnect(_ provider: ProviderID) {
        folders.disconnect(provider)
        objectWillChange.send()
        refreshSoon()
    }

    func folderPath(_ provider: ProviderID) -> String? {
        guard let url = folders.url(for: provider) else { return nil }
        return url.path.replacingOccurrences(of: HomeDirectory.real.path, with: "~")
    }

    // MARK: Derived values

    func pace(for limit: UsageLimit) -> Pace {
        Pace.compute(utilization: limit.utilization, resetsAt: limit.resetsAt, window: limit.window, now: now)
    }

    var menuTitle: String {
        guard let (_, limit) = LimitResolver.headline(in: providers, now: now) else {
            return hasLoaded ? "AI" : "--"
        }
        return Format.percent(limit.utilization)
    }

    var menuIcon: String {
        guard let (_, limit) = LimitResolver.headline(in: providers, now: now) else {
            return "gauge.with.dots.needle.0percent"
        }
        switch pace(for: limit).status {
        case .behind: return "tortoise.fill"
        case .ahead: return "hare.fill"
        case .maxed: return "checkmark.circle.fill"
        default: return "gauge.with.dots.needle.50percent"
        }
    }

    func summary(_ range: TokenRange) -> TokenSummary {
        TokenSummary.make(from: providers.flatMap(\.entries), since: range.start(now: now))
    }
}

#if DIRECT_BUILD
// Direct download builds can ask Anthropic for live limits with the login Claude Code
// already keeps on this Mac. None of this is compiled into the App Store build.
extension UsageStore {
    var usesClaudeLogin: Bool {
        (defaults.object(forKey: "claudeLogin") as? Bool) ?? true
    }

    func setUsesClaudeLogin(_ enabled: Bool) {
        defaults.set(enabled, forKey: "claudeLogin")
        objectWillChange.send()
        Task { await refresh(force: true) }
    }

    private func fetchLiveLimits(force: Bool) async {
        let minimumGap: TimeInterval = force ? 30 : liveInterval - 30
        guard now >= liveBackoffUntil else {
            if force {
                liveMessage = "Anthropic is rate limiting the usage check. Trying again in \(Format.duration(liveBackoffUntil.timeIntervalSince(now)))."
            }
            return
        }
        guard now.timeIntervalSince(lastLiveAttempt) >= minimumGap else { return }
        lastLiveAttempt = now

        do {
            let credentials = try await Task.detached(priority: .utility) {
                try CredentialStore.load()
            }.value
            livePlan = credentials.subscriptionType
            if credentials.isExpired() {
                liveMessage = "Your Claude Code login expired. Open Claude Code once and it'll renew itself."
                return
            }
            let data = try await UsageAPI.fetch(token: credentials.accessToken)
            rawLiveResponse = String(decoding: data, as: UTF8.self)
            guard let parsed = UsageParser.parse(data) else { throw UsageAPIError.unreadable }
            liveSnapshot = parsed
            liveMessage = parsed.limits.isEmpty
                ? "Anthropic sent back no limits for this account. Copy the raw response in Settings to see what it said."
                : nil
        } catch let error as CredentialError {
            switch error {
            case .notFound:
                liveMessage = "Can't find a Claude Code login on this Mac. Sign in with Claude Code first."
            case .malformed:
                liveMessage = "Found Claude Code logins, but none of them hold a usable token. Run claude once to refresh it."
            }
        } catch let error as UsageAPIError {
            switch error {
            case .unauthorized:
                liveMessage = "Anthropic rejected the login. Open Claude Code once to renew it."
            case .rateLimited(let retryAfter):
                let wait = max(retryAfter ?? 0, 600)
                liveBackoffUntil = Date().addingTimeInterval(wait)
                liveMessage = "Rate limited by Anthropic. Backing off for \(Format.duration(wait))."
            case .http(let code):
                liveMessage = "The usage check failed with HTTP \(code)."
            case .unreadable:
                liveMessage = "Anthropic answered, but not in a shape this app understands."
            }
        } catch {
            liveMessage = "Couldn't reach Anthropic. \(error.localizedDescription)"
        }
    }
}
#endif
