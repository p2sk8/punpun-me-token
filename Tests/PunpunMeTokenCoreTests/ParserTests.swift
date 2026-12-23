import XCTest
@testable import PunpunMeTokenCore

final class ParserTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_019_000)

    private func claude(_ json: String) throws -> [UsageLimit] {
        try ClaudeParser.parse(Data(json.utf8)).groups[0].limits
    }

    private func antigravity(_ buckets: String) throws -> [UsageLimit] {
        let json = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[\#(buckets)]}]}}}"#
        return try AntigravityParser.parse(Data(json.utf8), now: now).groups[0].limits
    }

    // MARK: Claude

    func testClaudeNormal() throws {
        let json = #"{"five_hour":{"used_percentage":33.6,"resets_at":1798020000},"seven_day":{"used_percentage":0,"resets_at":1798100000},"updated_at":1798018990}"#
        let limits = try claude(json)
        XCTAssertEqual(limits.map { $0.displayPercent(at: now) }, [34, 0])
        XCTAssertEqual(limits[0].resetsAt, Date(timeIntervalSince1970: 1_798_020_000))
        XCTAssertEqual(try ClaudeParser.parse(Data(json.utf8)).updatedAt, Date(timeIntervalSince1970: 1_798_018_990))
    }

    func testClaudeMissingWindowsAreUnknownNotZero() throws {
        XCTAssertEqual(try claude(#"{"five_hour":null,"updated_at":1}"#).map { $0.displayPercent(at: now) }, [nil, nil])
        XCTAssertEqual(try claude(#"{"five_hour":{"resets_at":1798020000}}"#)[0].displayPercent(at: now), nil)
    }

    func testClaudeExpiredWindowIsUnknown() throws {
        let limits = try claude(#"{"five_hour":{"used_percentage":80,"resets_at":1798019000},"seven_day":{"used_percentage":41,"resets_at":1798100000}}"#)
        XCTAssertEqual(limits.map { $0.displayPercent(at: now) }, [nil, 41])
    }

    func testClaudeMalformedThrows() {
        XCTAssertThrowsError(try ClaudeParser.parse(Data("{".utf8)))
    }

    // MARK: Claude /usage

    private func usage(_ text: String, error: Bool = false, at date: Date? = nil) throws -> [UsageLimit] {
        let data = try JSONSerialization.data(withJSONObject: ["is_error": error, "result": text])
        return try ClaudeParser.parseUsageCommand(data, now: date ?? now).groups[0].limits
    }

    func testUsageCommandNormal() throws {
        let limits = try usage("""
        You are currently using your subscription to power your Claude Code usage

        Current session: 46% used · 4h 28m of 5h · resets Dec 23 at 5:30pm (Asia/Bangkok)
        Current week (all models): 51% used · day 4 of 7 · resets Dec 27 at 11am (Asia/Bangkok)

          86%  Start fresh when you switch tasks
        """)
        XCTAssertEqual(limits.map { $0.displayPercent(at: now) }, [46, 51])
        XCTAssertEqual(limits.map(\.resetsAt), [Date(timeIntervalSince1970: 1_798_021_800), Date(timeIntervalSince1970: 1_798_344_000)])
    }

    func testUsageCommandResetAcrossNewYear() throws {
        let newYearsEve = Date(timeIntervalSince1970: 1_798_700_400) // 2026-12-31 07:00 UTC
        let limit = try usage("Current session: 5% used · resets Jan 1 at 1am (UTC)", at: newYearsEve)[0]
        XCTAssertEqual(limit.resetsAt, Date(timeIntervalSince1970: 1_798_765_200))
    }

    func testUsageCommandMissingOrUnreadableIsUnknown() throws {
        let limits = try usage("Current session: 46% used · resets soon\nCurrent week (all models): 51% used · resets Dec 27 at 11am (Asia/Bangkok)")
        XCTAssertEqual(limits.map { $0.displayPercent(at: now) }, [nil, 51])
        XCTAssertThrowsError(try usage("Something else entirely"))
        XCTAssertThrowsError(try usage("Current session: 46% used", error: true))
    }

    func testUsageCommandExpiredIsUnknown() throws {
        XCTAssertNil(try usage("Current session: 46% used · resets Dec 23 at 9am (Asia/Bangkok)")[0].displayPercent(at: now))
    }

    func testMergePrefersNewerAndFillsGaps() throws {
        let hook = try ClaudeParser.parse(Data(#"{"five_hour":{"used_percentage":44,"resets_at":1798021800},"seven_day":{"used_percentage":50,"resets_at":1798344000},"updated_at":1798018000}"#.utf8))
        let newer = UsageSnapshot(groups: [UsageGroup(id: "claude", name: nil, limits: [
            UsageLimit(id: "five_hour", name: "5-hour", usedPercent: 46, resetsAt: now.addingTimeInterval(600)),
            UsageLimit(id: "seven_day", name: "Weekly", usedPercent: nil, resetsAt: nil),
        ])], updatedAt: now)
        for merged in [ClaudeParser.merge(hook, newer, now: now), ClaudeParser.merge(newer, hook, now: now)] {
            XCTAssertEqual(merged.groups[0].limits.map { $0.displayPercent(at: now) }, [46, 50])
            XCTAssertEqual(merged.updatedAt, now)
        }
    }

    // MARK: Antigravity

    func testAntigravityNormal() throws {
        let limits = try antigravity(#"{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.939417839050293,"reset_time":"2026-12-30T07:45:09Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.7851933836936951,"reset_time":"2026-12-23T12:45:09Z"},{"id":"3p-5h","window":"5h","remaining_fraction":1}"#)
        XCTAssertEqual(limits.map { $0.displayPercent(at: now) }, [6, 21, 0])
        XCTAssertEqual(limits.map(\.name), ["Weekly", "5-hour", "5-hour"])
        XCTAssertEqual(limits[1].resetsAt, Date(timeIntervalSince1970: 1_798_029_909))
        XCTAssertNil(limits[2].resetsAt)
    }

    func testAntigravityMissingFractionIsUnknown() throws {
        XCTAssertNil(try antigravity(#"{"id":"x","window":"weekly","reset_time":"2026-12-30T07:45:09Z"}"#)[0].displayPercent(at: now))
    }

    func testAntigravityExpiredWindowIsUnknown() throws {
        XCTAssertNil(try antigravity(#"{"id":"x","window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-23T01:00:00Z"}"#)[0].displayPercent(at: now))
    }

    func testAntigravityUnknownWindowDropsRemainingFromLabel() throws {
        XCTAssertEqual(try antigravity(#"{"name":"Daily Limit Remaining","window":"24h","remaining_fraction":0.5}"#)[0].name, "Daily Limit")
    }

    func testAntigravityFailuresThrow() {
        for json in ["", #"{"status":"ERROR"}"#, #"{"status":"SUCCESS"}"#, #"{"status":"SUCCESS","command":{"data":{"groups":[]}}}"#] {
            XCTAssertThrowsError(try AntigravityParser.parse(Data(json.utf8), now: now), json)
        }
    }

    // MARK: Display

    func testLevels() {
        XCTAssertEqual([0, 69, 70, 89, 90, 100].map(UsageLevel.init(percent:)),
                       [.normal, .normal, .warning, .warning, .critical, .critical])
    }

    func testAbsurdValuesDoNotCrash() throws {
        for sign in ["", "-"] {
            let json = #"{"five_hour":{"used_percentage":\#(sign)1e300,"resets_at":\#(sign)1e300},"updated_at":\#(sign)1e300}"#
            let snapshot = try ClaudeParser.parse(Data(json.utf8))
            let limit = snapshot.groups[0].limits[0]
            _ = limit.displayPercent(at: now)
            _ = UsageFormat.countdown(to: limit.resetsAt, now: now)
            _ = UsageFormat.updated(snapshot.updatedAt, now: now)
        }
    }

    func testSavedSnapshotIsPrivate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        ClaudeParser.empty.save(to: url)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testFormatting() {
        XCTAssertEqual(UsageFormat.percent(nil), "–")
        XCTAssertEqual(UsageFormat.percent(0), "0%")
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(8040), now: now), "Resets in 2h 14m")
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(280_800), now: now), "Resets in 3d 6h")
        XCTAssertEqual(UsageFormat.updated(now.addingTimeInterval(-125), now: now), "Updated 2 min ago")
    }
}
