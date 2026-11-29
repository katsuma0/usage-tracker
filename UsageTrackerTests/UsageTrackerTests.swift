import XCTest
@testable import UsageTracker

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

final class TokenLogTests: XCTestCase {
    private func line(id: String, output: Int, time: String = "2026-11-29T06:03:40.049Z", model: String = "claude-fable-5-2") -> String {
        """
        {"type":"assistant","timestamp":"\(time)","requestId":"req_1","message":{"id":"\(id)","model":"\(model)","usage":{"input_tokens":2,"output_tokens":\(output),"cache_creation_input_tokens":300,"cache_read_input_tokens":4000}}}
        """
    }

    func testParsesUsageLine() throws {
        let entry = try XCTUnwrap(TokenLogParser.parseLine(Data(line(id: "msg_1", output: 221).utf8)))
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
        let entries = TokenLogParser.entries(in: Data(text.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first?.counts.output, 90)
    }

    func testSummaryFiltersByTimeAndGroupsByModel() {
        let text = [
            line(id: "a", output: 10, time: "2026-11-29T01:00:00Z"),
            line(id: "b", output: 20, time: "2026-11-29T05:00:00Z"),
            line(id: "c", output: 30, time: "2026-11-29T06:00:00Z", model: "claude-haiku-5-5"),
        ].joined(separator: "\n")
        let entries = TokenLogParser.entries(in: Data(text.utf8))
        let start = DateParser.parse("2026-11-29T04:00:00Z")!
        let summary = TokenSummary.make(from: entries, since: start)
        XCTAssertEqual(summary.messages, 2)
        XCTAssertEqual(summary.counts.output, 50)
        XCTAssertEqual(summary.models.map(\.model), ["claude-haiku-5-5", "claude-fable-5-2"])
    }

    func testScannerReadsFilesAndDedupesAcrossThem() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = dir.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try line(id: "msg_1", output: 5).write(to: project.appendingPathComponent("one.jsonl"), atomically: true, encoding: .utf8)
        try [line(id: "msg_1", output: 5), line(id: "msg_2", output: 9)].joined(separator: "\n")
            .write(to: project.appendingPathComponent("two.jsonl"), atomically: true, encoding: .utf8)

        let scanner = TokenLogScanner(roots: [dir])
        let entries = await scanner.scan(since: .distantPast)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.reduce(0) { $0 + $1.counts.output }, 14)
    }
}

final class CredentialAndFormatTests: XCTestCase {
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

    func testRejectsCredentialsWithoutToken() {
        XCTAssertThrowsError(try CredentialStore.parse(Data("{\"claudeAiOauth\":{}}".utf8)))
    }

    func testRequestCarriesAuthHeaders() {
        let request = UsageAPI.request(token: "abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20")
    }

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
