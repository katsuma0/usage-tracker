import Foundation
import SwiftUI

@MainActor
final class UsageStore: ObservableObject {
    enum TokenRange: String, CaseIterable, Identifiable {
        case session = "Session"
        case today = "Today"
        case week = "Week"
        var id: String { rawValue }
    }

    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var plan: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var entries: [TokenEntry] = []
    @Published private(set) var now = Date()
    @Published private(set) var isRefreshing = false
    private(set) var rawResponse: String?

    private let scanner = TokenLogScanner()
    private var loop: Task<Void, Never>?
    private var lastFetchAttempt = Date.distantPast
    private var backoffUntil = Date.distantPast

    /// The endpoint rate limits hard, so don't poll it faster than this.
    private let fetchInterval: TimeInterval = 300
    private let tickInterval: TimeInterval = 60

    init() {
        // Unit tests host inside the app. Don't poll or touch the Keychain during them.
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

    func refresh(force: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        now = Date()

        let cutoff = now.addingTimeInterval(-8 * 86_400)
        entries = await scanner.scan(since: cutoff)

        let minimumGap: TimeInterval = force ? 30 : fetchInterval - tickInterval / 2
        guard now >= backoffUntil, now.timeIntervalSince(lastFetchAttempt) >= minimumGap else {
            if force, now < backoffUntil {
                errorMessage = "Anthropic is rate limiting the usage check. Trying again in \(Format.duration(backoffUntil.timeIntervalSince(now)))."
            }
            return
        }
        lastFetchAttempt = now
        await fetchUsage()
    }

    private func fetchUsage() async {
        do {
            let credentials = try await Task.detached(priority: .utility) {
                try CredentialStore.load()
            }.value
            plan = credentials.subscriptionType
            if credentials.isExpired() {
                errorMessage = "Your Claude Code login expired. Open Claude Code once and it'll renew itself."
                return
            }
            let data = try await UsageAPI.fetch(token: credentials.accessToken)
            rawResponse = String(decoding: data, as: UTF8.self)
            guard let parsed = UsageParser.parse(data) else { throw UsageAPIError.unreadable }
            snapshot = parsed
            errorMessage = parsed.limits.isEmpty
                ? "Anthropic sent back no limits for this account. Copy the raw response from the footer to see what it said."
                : nil
        } catch let error as CredentialError {
            switch error {
            case .notFound:
                errorMessage = "Can't find a Claude Code login on this Mac. Sign in with Claude Code first."
            case .malformed:
                errorMessage = "Found the Claude Code login but couldn't read it."
            }
        } catch let error as UsageAPIError {
            switch error {
            case .unauthorized:
                errorMessage = "Anthropic rejected the login. Open Claude Code once to renew it. Tokens from setup-token won't work here."
            case .rateLimited(let retryAfter):
                let wait = max(retryAfter ?? 0, 600)
                backoffUntil = Date().addingTimeInterval(wait)
                errorMessage = "Rate limited by Anthropic. Backing off for \(Format.duration(wait))."
            case .http(let code):
                errorMessage = "The usage check failed with HTTP \(code)."
            case .unreadable:
                errorMessage = "Anthropic answered, but not in a shape this app understands."
            }
        } catch {
            errorMessage = "Couldn't reach Anthropic. \(error.localizedDescription)"
        }
    }

    // MARK: Derived values

    func pace(for limit: UsageLimit) -> Pace {
        Pace.compute(utilization: limit.utilization, resetsAt: limit.resetsAt, window: limit.window, now: now)
    }

    /// The limit worth showing in the menu bar: the running session, or the week if you're idle.
    var headlineLimit: UsageLimit? {
        guard let snapshot else { return nil }
        if let session = snapshot.session, let reset = session.resetsAt, reset > now { return session }
        return snapshot.weekly ?? snapshot.limits.first
    }

    var menuTitle: String {
        guard let limit = headlineLimit else { return "--" }
        return Format.percent(limit.utilization)
    }

    var menuIcon: String {
        guard let limit = headlineLimit else { return "gauge.with.dots.needle.0percent" }
        switch pace(for: limit).status {
        case .behind: return "tortoise.fill"
        case .ahead: return "hare.fill"
        case .maxed: return "checkmark.circle.fill"
        default: return "gauge.with.dots.needle.50percent"
        }
    }

    func rangeStart(_ range: TokenRange) -> Date {
        switch range {
        case .session:
            if let reset = snapshot?.session?.resetsAt, reset > now {
                return reset.addingTimeInterval(-UsageParser.fiveHours)
            }
            return now.addingTimeInterval(-UsageParser.fiveHours)
        case .today:
            return Calendar.current.startOfDay(for: now)
        case .week:
            if let reset = snapshot?.weekly?.resetsAt, reset > now {
                return reset.addingTimeInterval(-UsageParser.sevenDays)
            }
            return now.addingTimeInterval(-UsageParser.sevenDays)
        }
    }

    func summary(_ range: TokenRange) -> TokenSummary {
        TokenSummary.make(from: entries, since: rangeStart(range))
    }
}
