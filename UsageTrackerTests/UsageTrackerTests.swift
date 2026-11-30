import XCTest
#if canImport(UsageCore)
@testable import UsageCore
#else
@testable import UsageTracker
#endif

final class UsageParserTests: XCTestCase {
    func testParsesTopLevelBucketsAndSkipsNulls() throws {
        let json = """
        {"five_hour":{"utilization":42.0,"resets_at":"2026-11-29T10:00:00.123456+00:00"},
         "seven_day":{"utilization":61,"resets_at":"2026-12-03T09:00:00Z"},
         "seven_day_opus":{"utilization":0.0,"resets_at":null},
         "seven_day_oauth_apps":null,
         "extra_usage":{"is_enabled":true,"monthly_limit":5000,"used_credits":1250,"utilization":25.0}}
        """
        let snapshot = try XCTUnwrap(UsageParser.parse(Data(json.utf8)))
        XCTAssertEqual(snapshot.limits.map(\.id), ["five_hour", "seven_day", "seven_day_opus"])
        XCTAssertEqual(snapshot.session?.utilization, 42)
        XCTAssertNotNil(snapshot.session?.resetsAt)
        XCTAssertEqual(snapshot.session?.window, UsageParser.fiveHours)
        XCTAssertEqual(snapshot.weekly?.title, "Weekly, all models")
        XCTAssertEqual(snapshot.limits[2].title, "Weekly, Opus")
        XCTAssertNil(snapshot.limits[2].resetsAt)
        XCTAssertEqual(snapshot.extra?.isEnabled, true)
        XCTAssertEqual(snapshot.extra?.utilization, 25)
    }

    func testParsesModelLimitsArray() throws {
        let json = """
        {"five_hour":{"utilization":1,"resets_at":"2026-11-29T10:00:00Z"},
         "limits":[{"scope":{"model":"claude-fable-5-2"},"percent":73.5,"resets_at":"2026-12-03T09:00:00Z","group":"weekly"},
                   {"scope":{},"percent":"oops"}]}
        """
        let snapshot = try XCTUnwrap(UsageParser.parse(Data(json.utf8)))
        XCTAssertEqual(snapshot.limits.count, 2)
        let fable = try XCTUnwrap(snapshot.limits.first { $0.id == "model:claude-fable-5-2" })
        XCTAssertEqual(fable.title, "Weekly, Fable 5.2")
        XCTAssertEqual(fable.utilization, 73.5)
        XCTAssertEqual(fable.window, UsageParser.sevenDays)
    }

    func testRejectsGarbage() {
        XCTAssertNil(UsageParser.parse(Data("not json".utf8)))
    }
}

final class PaceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let window: TimeInterval = 5 * 3_600

    private func pace(used: Double, hoursLeft: Double) -> Pace {
        Pace.compute(utilization: used, resetsAt: now.addingTimeInterval(hoursLeft * 3_600), window: window, now: now)
    }

    func testOnTrack() {
        let p = pace(used: 50, hoursLeft: 2.5)
        XCTAssertEqual(p.status, .onTrack)
        XCTAssertEqual(p.expected, 50, accuracy: 0.001)
        XCTAssertEqual(p.projected ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(p.neededPerHour ?? 0, 20, accuracy: 0.001)
    }

    func testBehindReportsWaste() {
        let p = pace(used: 20, hoursLeft: 1)
        guard case .behind(let unused) = p.status else { return XCTFail("expected behind, got \(p.status)") }
        XCTAssertEqual(unused, 75, accuracy: 0.001)
        XCTAssertTrue(p.advice(window: window).contains("80% an hour"))
    }

    func testAheadReportsEarlyLimit() {
        let p = pace(used: 80, hoursLeft: 3)
        guard case .ahead(let early) = p.status else { return XCTFail("expected ahead, got \(p.status)") }
        XCTAssertEqual(early, 2.5 * 3_600, accuracy: 1)
    }

    func testEdges() {
        XCTAssertEqual(pace(used: 100, hoursLeft: 2).status, .maxed)
        XCTAssertEqual(pace(used: 1, hoursLeft: 4.95).status, .justStarted)
        XCTAssertEqual(Pace.compute(utilization: 10, resetsAt: nil, window: window, now: now).status, .idle)
    }

    func testWeeklyAdviceUsesDays() {
        let week = UsageParser.sevenDays
        let p = Pace.compute(utilization: 10, resetsAt: now.addingTimeInterval(3 * 86_400), window: week, now: now)
        XCTAssertTrue(p.advice(window: week).contains("30% a day"))
    }
}

final class ClaudeLogTests: XCTestCase {
    private func line(id: String, output: Int, time: String = "2026-11-29T06:03:40.049Z", model: String = "claude-fable-5-2") -> String {
        """
        {"type":"assistant","timestamp":"\(time)","requestId":"req_1","message":{"id":"\(id)","model":"\(model)","usage":{"input_tokens":2,"output_tokens":\(output),"cache_creation_input_tokens":300,"cache_read_input_tokens":4000}}}
        """
    }

    func testParsesUsageLine() throws {
        let entry = try XCTUnwrap(ClaudeLogParser.parse(Data(line(id: "msg_1", output: 221).utf8)).entries.first)
        XCTAssertEqual(entry.provider, .claude)
        XCTAssertEqual(entry.model, "claude-fable-5-2")
        XCTAssertEqual(entry.counts, TokenCounts(input: 2, output: 221, cacheWrite: 300, cacheRead: 4000))
        XCTAssertEqual(entry.counts.total, 4523)
    }

    func testKeepsLastLinePerResponseAndIgnoresNoise() {
        let text = [
            line(id: "msg_1", output: 5),
            "{\"type\":\"user\",\"message\":{\"content\":\"what is my usage\"}}",
            line(id: "msg_1", output: 90),
            line(id: "msg_2", output: 10, model: "<synthetic>"),
            "half a line {",
            line(id: "msg_3", output: 7),
        ].joined(separator: "\n")
        let entries = ClaudeLogParser.parse(Data(text.utf8)).entries
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first?.counts.output, 90)
    }

    func testSummaryFiltersByTimeAndGroupsByModel() {
        let text = [
            line(id: "a", output: 10, time: "2026-11-29T01:00:00Z"),
            line(id: "b", output: 20, time: "2026-11-29T05:00:00Z"),
            line(id: "c", output: 30, time: "2026-11-29T06:00:00Z", model: "claude-haiku-5-5"),
        ].joined(separator: "\n")
        let entries = ClaudeLogParser.parse(Data(text.utf8)).entries
        let start = DateParser.parse("2026-11-29T04:00:00Z")!
        let summary = TokenSummary.make(from: entries, since: start)
        XCTAssertEqual(summary.messages, 2)
        XCTAssertEqual(summary.counts.output, 50)
        XCTAssertEqual(summary.models.map(\.model), ["claude-haiku-5-5", "claude-fable-5-2"])
    }

    func testScannerReadsFilesAndDedupesAcrossThem() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = dir.appendingPathComponent("projects/demo")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try line(id: "msg_1", output: 5).write(to: project.appendingPathComponent("one.jsonl"), atomically: true, encoding: .utf8)
        try [line(id: "msg_1", output: 5), line(id: "msg_2", output: 9)].joined(separator: "\n")
            .write(to: project.appendingPathComponent("two.jsonl"), atomically: true, encoding: .utf8)
        // A stray file outside projects/ must be ignored.
        try line(id: "msg_9", output: 500).write(to: dir.appendingPathComponent("stray.jsonl"), atomically: true, encoding: .utf8)

        let scanner = LogScanner()
        let result = await scanner.scan(.claude, folder: dir, since: .distantPast)
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertEqual(result.entries.reduce(0) { $0 + $1.counts.output }, 14)
        let again = await scanner.scan(.claude, folder: dir, since: .distantPast)
        XCTAssertEqual(again, result)
    }
}

final class CodexLogTests: XCTestCase {
    private let log = """
    {"timestamp":"2026-11-30T08:00:00.000Z","type":"session_meta","payload":{"id":"abc","cwd":"/tmp"}}
    {"timestamp":"2026-11-30T08:00:01.000Z","type":"turn_context","payload":{"model":"gpt-5.1-codex"}}
    {"timestamp":"2026-11-30T08:01:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":100,"output_tokens":200,"reasoning_output_tokens":20,"total_tokens":1200},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":100,"output_tokens":200,"reasoning_output_tokens":20,"total_tokens":1200}},"rate_limits":{"primary":{"used_percent":10.0,"window_minutes":299,"resets_at":1800000000},"secondary":null,"plan_type":"plus"}}}
    {"timestamp":"2026-11-30T08:01:30.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":100,"output_tokens":200,"reasoning_output_tokens":20,"total_tokens":1200},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":100,"output_tokens":200,"reasoning_output_tokens":20,"total_tokens":1200}},"rate_limits":null}}
    {"timestamp":"2026-11-30T08:02:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":3000,"cached_input_tokens":1100,"output_tokens":500,"reasoning_output_tokens":20,"total_tokens":3500}},"rate_limits":null}}
    {"timestamp":"2026-11-30T08:03:00.000Z","ordinal":7,"type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":null,"primary":{"used_percent":22.5,"window_minutes":300,"resets_at":1800000000},"secondary":{"used_percent":12.5,"window_minutes":10080,"resets_in_seconds":3600},"credits":null,"plan_type":null}}}
    """

    func testCountsEachResponseOnceAndSplitsCachedInput() {
        let parsed = CodexLogParser.parse(Data(log.utf8))
        XCTAssertEqual(parsed.entries.count, 2)
        XCTAssertEqual(parsed.entries[0].model, "gpt-5.1-codex")
        XCTAssertEqual(parsed.entries[0].counts, TokenCounts(input: 900, output: 200, cacheWrite: 0, cacheRead: 100))
        // No last_token_usage on the second response, so it's the difference in running totals.
        XCTAssertEqual(parsed.entries[1].counts, TokenCounts(input: 1000, output: 300, cacheWrite: 0, cacheRead: 1000))
    }

    func testReadsNewestLimitsInBothResetFormats() throws {
        let parsed = CodexLogParser.parse(Data(log.utf8))
        XCTAssertEqual(parsed.plan, "plus")
        XCTAssertEqual(parsed.limits.map(\.limit.id), ["codex_primary", "codex_secondary"])
        let session = parsed.limits[0].limit
        XCTAssertEqual(session.title, "Current session")
        XCTAssertEqual(session.utilization, 22.5)
        XCTAssertEqual(session.resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(session.window, 300 * 60)
        let weekly = parsed.limits[1].limit
        XCTAssertEqual(weekly.title, "Weekly")
        let observed = try XCTUnwrap(DateParser.parse("2026-11-30T08:03:00.000Z"))
        XCTAssertEqual(weekly.resetsAt, observed.addingTimeInterval(3600))
    }

    func testScannerFindsRolloutsAndDedupesArchivedCopies() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let day = dir.appendingPathComponent("sessions/2026/11/30")
        let archive = dir.appendingPathComponent("archived_sessions")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try log.write(to: day.appendingPathComponent("rollout-2026-11-30T08-00-00-abc.jsonl"), atomically: true, encoding: .utf8)
        try log.write(to: archive.appendingPathComponent("rollout-2026-11-30T08-00-00-abc.jsonl"), atomically: true, encoding: .utf8)
        try log.write(to: day.appendingPathComponent("notes.jsonl"), atomically: true, encoding: .utf8)

        let result = await LogScanner().scan(.codex, folder: dir, since: .distantPast)
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertEqual(result.limits.map(\.id), ["codex_primary", "codex_secondary"])
        XCTAssertEqual(result.plan, "plus")
    }
}

final class GeminiLogTests: XCTestCase {
    func testJSONLKeepsLastCopyOfEachMessage() {
        let text = """
        {"sessionId":"s1","projectHash":"p","startTime":"2026-11-30T09:00:00.000Z","kind":"main"}
        {"id":"m1","timestamp":"2026-11-30T09:00:01.000Z","type":"user","content":"count my tokens"}
        {"id":"m2","timestamp":"2026-11-30T09:00:05.000Z","type":"gemini","content":"...","model":"gemini-3-pro"}
        {"id":"m2","timestamp":"2026-11-30T09:00:05.000Z","type":"gemini","content":"...","model":"gemini-3-pro","tokens":{"input":1000,"output":50,"cached":400,"thoughts":30,"tool":20,"total":1100}}
        {"$rewindTo":"m2"}
        {"id":"m3","timestamp":"2026-11-30T09:01:00.000Z","type":"gemini","content":"...","model":"gemini-3-flash","tokens":{"input":10,"output":2}}
        """
        let entries = GeminiLogParser.parse(Data(text.utf8), isLegacyDocument: false).entries
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].counts, TokenCounts(input: 620, output: 80, cacheWrite: 0, cacheRead: 400))
        XCTAssertEqual(entries[0].model, "gemini-3-pro")
        XCTAssertEqual(entries[1].counts.total, 12)
    }

    func testLegacyDocument() {
        let text = """
        {"sessionId":"s1","messages":[
          {"id":"m1","timestamp":"2026-11-30T09:00:01.000Z","type":"user","content":"hi"},
          {"id":"m2","timestamp":"2026-11-30T09:00:05.000Z","type":"gemini","model":"gemini-2.5-pro","tokens":{"input":100,"output":20,"cached":0,"thoughts":0,"tool":0,"total":120}}
        ]}
        """
        let entries = GeminiLogParser.parse(Data(text.utf8), isLegacyDocument: true).entries
        XCTAssertEqual(entries.map(\.counts.total), [120])
    }

    func testScannerOnlyReadsChatFolders() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let chats = dir.appendingPathComponent("tmp/project/chats")
        try FileManager.default.createDirectory(at: chats, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let message = "{\"id\":\"m1\",\"timestamp\":\"2026-11-30T09:00:05.000Z\",\"type\":\"gemini\",\"tokens\":{\"input\":5,\"output\":5}}"
        try message.write(to: chats.appendingPathComponent("session-1.jsonl"), atomically: true, encoding: .utf8)
        try message.replacingOccurrences(of: "m1", with: "m2")
            .write(to: dir.appendingPathComponent("tmp/project/other.jsonl"), atomically: true, encoding: .utf8)

        let result = await LogScanner().scan(.gemini, folder: dir, since: .distantPast)
        XCTAssertEqual(result.entries.map(\.key), ["gemini|m1"])
        XCTAssertEqual(result.entries.first?.model, "gemini")
    }
}

final class LimitSourceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func limit(_ id: String, used: Double, resetIn: TimeInterval?, window: TimeInterval) -> UsageLimit {
        UsageLimit(id: id, title: id, utilization: used, resetsAt: resetIn.map { now.addingTimeInterval($0) }, window: window)
    }

    func testStatusLineLinkReadsDocumentedShape() {
        let json = """
        {"model":{"id":"claude-fable-5-2","display_name":"Fable"},
         "rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},
                        "seven_day":{"used_percentage":41.2,"resets_at":1738857600},
                        "spend_limit":{"used_percentage":62.8,"resets_at":1740787200}}}
        """
        let limits = StatusLineLink.parse(Data(json.utf8))
        XCTAssertEqual(limits.map(\.id), ["five_hour", "seven_day"])
        XCTAssertEqual(limits[0].utilization, 23.5)
        XCTAssertEqual(limits[0].resetsAt, Date(timeIntervalSince1970: 1_738_425_600))
        XCTAssertEqual(limits[1].window, UsageParser.sevenDays)
        XCTAssertTrue(StatusLineLink.parse(Data("{\"model\":{}}".utf8)).isEmpty)
        XCTAssertTrue(StatusLineLink.settingsSnippet.contains(StatusLineLink.fileName))
    }

    func testStaleReadingsRollOverToZero() {
        let stale = limit("five_hour", used: 80, resetIn: -60, window: UsageParser.fiveHours)
        let fresh = limit("seven_day", used: 40, resetIn: 3600, window: UsageParser.sevenDays)
        let resolved = LimitResolver.resolve(provider: .claude, live: [], linked: [stale, fresh], logged: [],
                                             weeklyBudget: 0, entries: [], now: now)
        XCTAssertEqual(resolved[0].utilization, 0)
        XCTAssertNil(resolved[0].resetsAt)
        XCTAssertEqual(resolved[1], fresh)
    }

    func testLiveLimitsBeatLinkedAndLogged() {
        let live = limit("five_hour", used: 1, resetIn: 60, window: UsageParser.fiveHours)
        let linked = limit("five_hour", used: 2, resetIn: 60, window: UsageParser.fiveHours)
        let logged = limit("codex_primary", used: 3, resetIn: 60, window: UsageParser.fiveHours)
        func pick(_ a: [UsageLimit], _ b: [UsageLimit], _ c: [UsageLimit]) -> Double? {
            LimitResolver.resolve(provider: .claude, live: a, linked: b, logged: c, weeklyBudget: 0, entries: [], now: now).first?.utilization
        }
        XCTAssertEqual(pick([live], [linked], [logged]), 1)
        XCTAssertEqual(pick([], [linked], [logged]), 2)
        XCTAssertEqual(pick([], [], [logged]), 3)
        XCTAssertNil(pick([], [], []))
    }

    func testWeeklyBudgetCountsOnlyThisWeekAndThisProvider() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        let week = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: now))
        func entry(_ provider: ProviderID, _ key: String, at date: Date, tokens: Int) -> TokenEntry {
            TokenEntry(provider: provider, key: key, timestamp: date, model: "m", counts: TokenCounts(input: tokens))
        }
        let entries = [
            entry(.gemini, "a", at: week.start.addingTimeInterval(10), tokens: 250),
            entry(.gemini, "b", at: week.start.addingTimeInterval(-10), tokens: 9_000),
            entry(.codex, "c", at: week.start.addingTimeInterval(10), tokens: 9_000),
        ]
        let budget = try XCTUnwrap(BudgetLimit.make(provider: .gemini, weeklyTokens: 1_000, entries: entries, now: now, calendar: calendar))
        XCTAssertEqual(budget.utilization, 25)
        XCTAssertEqual(budget.resetsAt, week.end)
        XCTAssertEqual(budget.window, 7 * 86_400)
        XCTAssertNil(BudgetLimit.make(provider: .gemini, weeklyTokens: 0, entries: entries, now: now, calendar: calendar))

        let resolved = LimitResolver.resolve(provider: .gemini, live: [], linked: [], logged: [],
                                             weeklyBudget: 1_000, entries: entries, now: now, calendar: calendar)
        XCTAssertEqual(resolved.map(\.id), ["gemini_budget"])
    }

    func testHeadlinePrefersRunningSessionOverWeekly() {
        let weekly = limit("seven_day", used: 40, resetIn: 86_400, window: UsageParser.sevenDays)
        let idleSession = limit("five_hour", used: 0, resetIn: nil, window: UsageParser.fiveHours)
        let codexSession = limit("codex_primary", used: 60, resetIn: 600, window: UsageParser.fiveHours)
        let states = [
            ProviderState(id: .claude, access: .granted, limits: [idleSession, weekly]),
            ProviderState(id: .codex, access: .granted, limits: [codexSession]),
        ]
        let pick = LimitResolver.headline(in: states, now: now)
        XCTAssertEqual(pick?.0, .codex)
        XCTAssertEqual(pick?.1.id, "codex_primary")
        XCTAssertEqual(LimitResolver.headline(in: [states[0]], now: now)?.1.id, "seven_day")
        XCTAssertNil(LimitResolver.headline(in: [], now: now))
    }

    func testSampleDataCoversEveryProvider() {
        let states = SampleData.states(now: now)
        XCTAssertEqual(states.map(\.id), ProviderID.allCases)
        XCTAssertTrue(states.allSatisfy { !$0.limits.isEmpty && !$0.entries.isEmpty })
        XCTAssertNotNil(LimitResolver.headline(in: states, now: now))
        XCTAssertGreaterThan(TokenSummary.make(from: states.flatMap(\.entries), since: TokenRange.fiveHours.start(now: now)).messages, 0)
    }

    func testTokenRanges() {
        XCTAssertEqual(TokenRange.fiveHours.start(now: now), now.addingTimeInterval(-18_000))
        XCTAssertEqual(TokenRange.week.start(now: now), now.addingTimeInterval(-604_800))
        XCTAssertLessThanOrEqual(TokenRange.today.start(now: now), now)
        XCTAssertTrue(ProviderID.claude.defaultFolder.path.hasSuffix("/.claude"))
    }
}

final class CredentialAndFormatTests: XCTestCase {
    #if DIRECT_BUILD
    func testParsesClaudeCodeCredentials() throws {
        let json = """
        {"claudeAiOauth":{"accessToken":"test-token","refreshToken":"r","expiresAt":1800000000000,"scopes":["user:inference","user:profile"],"subscriptionType":"max"}}
        """
        let creds = try CredentialStore.parse(Data(json.utf8))
        XCTAssertEqual(creds.accessToken, "test-token")
        XCTAssertEqual(creds.expiresAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(creds.subscriptionType, "max")
        XCTAssertTrue(creds.isExpired(now: Date(timeIntervalSince1970: 1_800_000_001)))
        XCTAssertFalse(creds.isExpired(now: Date(timeIntervalSince1970: 1_700_000_000)))
    }

    func testFindsEveryClaudeCodeKeychainEntry() {
        let dump = """
            "svce"<blob>="Claude Safe Storage"
            "svce"<blob>="Claude Code-credentials-bfeaef1a"
            "svce"<blob>="Claude Code-credentials-90f35c87"
            "svce"<blob>="Claude Code-write-check"
            "svce"<blob>="Claude Code-credentials"
            "svce"<blob>="Claude Code-credentials-bfeaef1a"
        """
        XCTAssertEqual(CredentialStore.serviceNames(fromDump: dump),
                       ["Claude Code-credentials", "Claude Code-credentials-bfeaef1a", "Claude Code-credentials-90f35c87"])
        XCTAssertEqual(CredentialStore.serviceNames(fromDump: ""), ["Claude Code-credentials"])
    }

    func testPicksFreshestUsableLogin() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func creds(_ token: String, expiresIn: TimeInterval, scopes: [String] = ["user:inference", "user:profile"]) -> ClaudeCredentials {
            ClaudeCredentials(accessToken: token, expiresAt: now.addingTimeInterval(expiresIn), scopes: scopes, subscriptionType: "max")
        }
        let stale = creds("stale", expiresIn: -3_600)
        let soon = creds("soon", expiresIn: 600)
        let later = creds("later", expiresIn: 7_200)
        let noProfile = creds("setup-token", expiresIn: 99_999, scopes: ["user:inference"])
        XCTAssertEqual(CredentialStore.best([stale, soon, later, noProfile], now: now)?.accessToken, "later")
        XCTAssertEqual(CredentialStore.best([stale, noProfile], now: now)?.accessToken, "stale")
        XCTAssertNil(CredentialStore.best([], now: now))
    }

    func testRejectsCredentialsWithoutToken() {
        XCTAssertThrowsError(try CredentialStore.parse(Data("{\"claudeAiOauth\":{}}".utf8)))
    }

    func testRequestCarriesAuthHeaders() {
        let request = UsageAPI.request(token: "abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20")
    }
    #endif

    func testFormatting() {
        XCTAssertEqual(Format.tokens(999), "999")
        XCTAssertEqual(Format.tokens(1_500), "1.5K")
        XCTAssertEqual(Format.tokens(2_000_000), "2M")
        XCTAssertEqual(Format.duration(2 * 3_600 + 14 * 60), "2h 14m")
        XCTAssertEqual(Format.duration(3 * 86_400 + 4 * 3_600), "3d 4h")
        XCTAssertEqual(Format.modelName("claude-fable-5-2"), "Fable 5.2")
        XCTAssertEqual(Format.modelName("claude-opus-4-1-20250805"), "Opus 4.1")
        XCTAssertNotNil(DateParser.parse("2026-11-29T10:00:00.123456+00:00"))
    }
}
