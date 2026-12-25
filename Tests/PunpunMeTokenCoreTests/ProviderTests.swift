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

    func testAntigravityUpdatesWhenAppIsClosedAndSavesCache() throws {
        let now = Date()
        let fresh = UsageSnapshot(groups: [
            UsageGroup(id: "0", name: "Gemini Models", limits: [
                UsageLimit(id: "gemini-weekly", name: "Weekly", usedPercent: 17, resetsAt: now.addingTimeInterval(600)),
                UsageLimit(id: "gemini-5h", name: "5-hour", usedPercent: 4, resetsAt: now.addingTimeInterval(600)),
            ]),
            UsageGroup(id: "1", name: "Claude and GPT models", limits: [
                UsageLimit(id: "3p-weekly", name: "Weekly", usedPercent: 50, resetsAt: now.addingTimeInterval(600)),
                UsageLimit(id: "3p-5h", name: "5-hour", usedPercent: 100, resetsAt: now.addingTimeInterval(600)),
            ]),
        ], updatedAt: now)

        let center = NotificationCenter()
        let provider = AntigravityProvider(
            directory: directory, bundleID: "invalid.not-running",
            notificationCenter: center, fetchUsage: { .success(fresh) }, now: { now })
        defer { provider.stop() }

        let updated = expectation(description: "updated")
        provider.onChange = { updated.fulfill() }
        provider.start()
        wait(for: [updated], timeout: 2)

        XCTAssertFalse(provider.isStale)
        XCTAssertNil(provider.message)
        XCTAssertEqual(provider.headlinePercent(at: now), 4)

        let savedData = try Data(contentsOf: directory.appendingPathComponent("antigravity.json"))
        XCTAssertEqual(try JSONDecoder().decode(UsageSnapshot.self, from: savedData), fresh)
    }

    func testAntigravityExpiredFiveHourDoesNotFallBackToWeekly() throws {
        let now = Date()
        let saved = UsageSnapshot(groups: [UsageGroup(id: "0", name: "Gemini Models", limits: [
            UsageLimit(id: "a", name: "Weekly", usedPercent: 12, resetsAt: now.addingTimeInterval(600)),
            UsageLimit(id: "b", name: "5-hour", usedPercent: 95, resetsAt: now.addingTimeInterval(-1)),
        ])], updatedAt: now.addingTimeInterval(-60))
        try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent("antigravity.json"))

        let provider = AntigravityProvider(
            directory: directory, bundleID: "invalid.not-running",
            notificationCenter: NotificationCenter(),
            fetchUsage: { .success(saved) }, now: { now })
        defer { provider.stop() }

        let updated = expectation(description: "updated")
        provider.onChange = { updated.fulfill() }
        provider.start()
        wait(for: [updated], timeout: 2)

        XCTAssertFalse(provider.isStale)
        XCTAssertNil(provider.headlinePercent(at: now), "expired 5-hour limit must not fall back to weekly")
    }

    func testAntigravityStaleWhenOldOrFailedAndKeepsErrorMessages() throws {
        var current = Date()
        let saved = UsageSnapshot(groups: [UsageGroup(id: "0", name: "Gemini Models", limits: [
            UsageLimit(id: "gemini-5h", name: "5-hour", usedPercent: 25, resetsAt: current.addingTimeInterval(600)),
        ])], updatedAt: current)
        try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent("antigravity.json"))

        var nextResult: Result<UsageSnapshot, Error> = .failure(AntigravityProvider.ToolError.cliNotFound)
        let provider = AntigravityProvider(
            directory: directory, notificationCenter: NotificationCenter(),
            fetchUsage: { nextResult }, now: { current })
        defer { provider.stop() }

        func runRefresh(expecting result: Result<UsageSnapshot, Error>) {
            nextResult = result
            let done = expectation(description: "refresh")
            provider.onChange = { done.fulfill() }
            provider.refresh()
            wait(for: [done], timeout: 2)
        }

        // Load cache via start with failure -> keeps cached value, marks stale with CLI not found.
        let first = expectation(description: "first")
        provider.onChange = { first.fulfill() }
        provider.start()
        wait(for: [first], timeout: 2)
        XCTAssertTrue(provider.isStale)
        XCTAssertEqual(provider.message, "agy CLI not found")
        XCTAssertEqual(provider.headlinePercent(at: current), 25)
        XCTAssertEqual(provider.consecutiveFailures, 1)

        runRefresh(expecting: .failure(CommandLineTool.Failure.timedOut))
        XCTAssertTrue(provider.isStale)
        XCTAssertEqual(provider.message, "agy timed out")
        XCTAssertEqual(provider.consecutiveFailures, 2)

        runRefresh(expecting: .failure(AntigravityParser.ParseError.noUsageData))
        XCTAssertTrue(provider.isStale)
        XCTAssertEqual(provider.message, "agy returned no usage. Try running: agy usage")
        XCTAssertEqual(provider.consecutiveFailures, 3)

        // Recovery clears failure state and resets backoff.
        runRefresh(expecting: .success(saved))
        XCTAssertFalse(provider.isStale)
        XCTAssertNil(provider.message)
        XCTAssertEqual(provider.consecutiveFailures, 0)

        // Aging past staleAfter makes numbers stale without a failure.
        current = current.addingTimeInterval(AntigravityProvider.staleAfter + 1)
        XCTAssertTrue(provider.isStale)
    }

    func testAntigravityWithoutHistoryIsUnknownAndStale() {
        let provider = AntigravityProvider(
            directory: directory, notificationCenter: NotificationCenter(),
            fetchUsage: { .failure(AntigravityParser.ParseError.noUsageData) })
        defer { provider.stop() }
        let done = expectation(description: "failed")
        provider.onChange = { done.fulfill() }
        provider.start()
        wait(for: [done], timeout: 2)
        XCTAssertTrue(provider.isStale)
        XCTAssertNil(provider.headlinePercent(at: Date()))
    }

    func testAntigravityNeverRunsTwoChecksAtOnce() {
        let now = Date()
        let snapshot = UsageSnapshot(groups: [], updatedAt: now)
        let started = expectation(description: "first started")
        let finished = expectation(description: "first finished")
        var resumeFetch: CheckedContinuation<Void, Never>?
        var calls = 0

        let provider = AntigravityProvider(
            directory: directory, notificationCenter: NotificationCenter(),
            fetchUsage: {
                calls += 1
                started.fulfill()
                await withCheckedContinuation { resumeFetch = $0 }
                return .success(snapshot)
            }, now: { now })
        defer { provider.stop() }
        provider.onChange = { finished.fulfill() }

        provider.refresh()
        wait(for: [started], timeout: 2)
        provider.refresh()
        provider.refresh()
        resumeFetch?.resume()
        wait(for: [finished], timeout: 2)

        XCTAssertEqual(calls, 1)
    }

    func testAntigravityBackoffSchedule() {
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 0), 60)
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 1), 60)
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 2), 120)
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 3), 240)
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 4), 480)
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 5), 900)
        XCTAssertEqual(AntigravityProvider.nextPollInterval(consecutiveFailures: 20), 900)
    }

    func testAntigravityChecksAgainAfterWake() {
        let now = Date()
        let snapshot = UsageSnapshot(groups: [], updatedAt: now)
        let center = NotificationCenter()
        let initial = expectation(description: "initial")
        let afterWake = expectation(description: "after wake")
        var calls = 0

        let provider = AntigravityProvider(
            directory: directory, notificationCenter: center, wakeDelay: 0.05,
            fetchUsage: {
                calls += 1
                return .success(snapshot)
            }, now: { now })
        defer { provider.stop() }

        provider.onChange = {
            if calls == 1 { initial.fulfill() }
            if calls == 2 { afterWake.fulfill() }
        }
        provider.start()
        wait(for: [initial], timeout: 2)

        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        wait(for: [afterWake], timeout: 2)
        XCTAssertEqual(calls, 2)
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
