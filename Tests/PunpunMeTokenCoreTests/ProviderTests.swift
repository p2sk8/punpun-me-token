import XCTest
@testable import PunpunMeTokenCore

@MainActor
final class ProviderTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testClosedAntigravityKeepsLastValueAsStale() throws {
        let now = Date()
        let saved = UsageSnapshot(groups: [UsageGroup(id: "0", name: "Gemini Models", limits: [
            UsageLimit(id: "a", name: "Weekly", usedPercent: 12, resetsAt: now.addingTimeInterval(600)),
            UsageLimit(id: "b", name: "5-hour", usedPercent: 95, resetsAt: now.addingTimeInterval(-1)),
        ])], updatedAt: now.addingTimeInterval(-300))
        try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent("antigravity.json"))

        let provider = AntigravityProvider(directory: directory, bundleID: "invalid.not-running")
        provider.start()
        XCTAssertTrue(provider.isStale)
        XCTAssertEqual(provider.message, "Antigravity is closed")
        XCTAssertNil(provider.headlinePercent(at: now), "expired 5-hour limit must not fall back to weekly")
    }

    func testAntigravityHeadlineUsesGeminiFiveHour() throws {
        let now = Date()
        let saved = UsageSnapshot(groups: [
            UsageGroup(id: "0", name: "Gemini Models", limits: [
                UsageLimit(id: "gemini-weekly", name: "Weekly", usedPercent: 17, resetsAt: now.addingTimeInterval(600)),
                UsageLimit(id: "gemini-5h", name: "5-hour", usedPercent: 4, resetsAt: now.addingTimeInterval(600)),
            ]),
            UsageGroup(id: "1", name: "Claude and GPT models", limits: [
                UsageLimit(id: "3p-weekly", name: "Weekly", usedPercent: 50, resetsAt: now.addingTimeInterval(600)),
                UsageLimit(id: "3p-5h", name: "5-hour", usedPercent: 100, resetsAt: now.addingTimeInterval(600)),
            ]),
        ], updatedAt: now)
        try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent("antigravity.json"))

        let provider = AntigravityProvider(directory: directory, bundleID: "invalid.not-running")
        provider.start()
        XCTAssertEqual(provider.headlinePercent(at: now), 4)
    }

    func testClosedAntigravityWithoutHistoryIsUnknown() {
        let provider = AntigravityProvider(directory: directory, bundleID: "invalid.not-running")
        provider.start()
        XCTAssertNil(provider.headlinePercent(at: Date()))
    }

    func testClaudeNoticesEachAtomicReplacement() throws {
        let provider = ClaudeProvider(directory: directory, pollsUsage: false)
        provider.start()
        XCTAssertNil(provider.headlinePercent(at: Date()))
        for percent in [10, 20] {
            let changed = expectation(description: "\(percent)")
            changed.assertForOverFulfill = false
            provider.onChange = { if provider.headlinePercent(at: Date()) == percent { changed.fulfill() } }
            let json = #"{"five_hour":{"used_percentage":\#(percent),"resets_at":\#(Date().timeIntervalSince1970 + 600)}}"#
            try Data(json.utf8).write(to: directory.appendingPathComponent("claude.json"), options: .atomic)
            wait(for: [changed], timeout: 3)
        }
    }

    func testProcessDetectionMatchesWholeName() {
        let ownName = ProcessInfo.processInfo.processName
        XCTAssertTrue(CommandLineTool.isRunning(ownName))
        XCTAssertFalse(CommandLineTool.isRunning(String(ownName.dropLast())))
    }
}
