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

    func testFormatting() {
        XCTAssertEqual(UsageFormat.percent(nil), "–")
        XCTAssertEqual(UsageFormat.percent(0), "0%")
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(8040), now: now), "Resets in 2h 14m")
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(280_800), now: now), "Resets in 3d 6h")
        XCTAssertEqual(UsageFormat.updated(now.addingTimeInterval(-125), now: now), "Updated 2 min ago")
    }
}
