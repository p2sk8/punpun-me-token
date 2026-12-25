import AppKit
import Foundation

/// Parses `agy usage --json` (field names taken from real agy 1.6.3 output).
public enum AntigravityParser {
    public enum ParseError: Error, Equatable {
        case unsuccessful(String)
        case noUsageData
    }

    private struct Response: Decodable {
        struct Command: Decodable { let data: Payload? }
        struct Payload: Decodable { let groups: [Group]? }
        struct Group: Decodable {
            let name: String?
            let buckets: [Bucket]?
        }
        struct Bucket: Decodable {
            let id: String?
            let name: String?
            let window: String?
            let remaining_fraction: Double?
            let reset_time: String?
        }
        let status: String?
        let command: Command?
    }

    public static func parse(_ data: Data, now: Date) throws -> UsageSnapshot {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.status == "SUCCESS" else {
            throw ParseError.unsuccessful(response.status ?? "missing status")
        }
        guard let groups = response.command?.data?.groups, !groups.isEmpty else {
            throw ParseError.noUsageData
        }
        return UsageSnapshot(groups: groups.enumerated().map { groupIndex, group in
            UsageGroup(id: "\(groupIndex)", name: group.name ?? "Unnamed group",
                       limits: (group.buckets ?? []).enumerated().map { index, bucket in
                UsageLimit(id: bucket.id ?? "\(groupIndex)-\(index)", name: label(for: bucket),
                           usedPercent: bucket.remaining_fraction.map { (1 - $0) * 100 },
                           resetsAt: bucket.reset_time.flatMap(date))
            })
        }, updatedAt: now)
    }

    /// agy names buckets "... Remaining", but this app shows percent used.
    private static func label(for bucket: Response.Bucket) -> String {
        switch bucket.window {
        case "5h": return "5-hour"
        case "weekly": return "Weekly"
        default:
            let name = bucket.name ?? bucket.window ?? "Limit"
            return name.replacingOccurrences(of: " Remaining", with: "")
        }
    }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: text)
    }
}

@MainActor
public final class AntigravityProvider: UsageProvider {
    public let name = "Antigravity"
    public let shortName = "A"
    public private(set) var snapshot = UsageSnapshot(groups: [], updatedAt: nil)
    public private(set) var message: String?
    public var onChange: (() -> Void)?

    public nonisolated static let pollInterval: TimeInterval = 60
    public nonisolated static let maxBackoffInterval: TimeInterval = 900
    public nonisolated static let staleAfter: TimeInterval = 300
    public nonisolated static let wakeDelay: TimeInterval = 5

    enum ToolError: Error { case cliNotFound }
    typealias Fetcher = @MainActor () async -> Result<UsageSnapshot, Error>

    private let bundleID: String
    private let cacheURL: URL
    private let notificationCenter: NotificationCenter
    private let wakeDelay: TimeInterval
    private let fetchUsage: Fetcher
    private let now: () -> Date
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    private var isPolling = false
    private var lastCheckFailed = false
    private var pendingWakeRefresh = false
    private(set) var consecutiveFailures = 0

    public convenience init(directory: URL = AppPaths.dataDirectory,
                            bundleID: String = "com.google.antigravity") {
        self.init(directory: directory, bundleID: bundleID,
                  notificationCenter: NSWorkspace.shared.notificationCenter,
                  wakeDelay: Self.wakeDelay, fetchUsage: Self.defaultFetcher, now: Date.init)
    }

    init(directory: URL, bundleID: String = "com.google.antigravity",
         notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         wakeDelay: TimeInterval = AntigravityProvider.wakeDelay,
         fetchUsage: @escaping Fetcher, now: @escaping () -> Date = Date.init) {
        self.bundleID = bundleID
        cacheURL = directory.appendingPathComponent("antigravity.json")
        self.notificationCenter = notificationCenter
        self.wakeDelay = wakeDelay
        self.fetchUsage = fetchUsage
        self.now = now
    }

    public var isStale: Bool {
        if lastCheckFailed { return true }
        return snapshot.updatedAt.map { now().timeIntervalSince($0) > Self.staleAfter } ?? true
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        if let data = try? Data(contentsOf: cacheURL),
           let saved = try? JSONDecoder().decode(UsageSnapshot.self, from: data) {
            snapshot = saved
        }
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(notificationCenter.addObserver(forName: event, object: nil, queue: .main) { [weak self, bundleID] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == bundleID else { return }
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleWake() }
        })
        refresh()
    }

    func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
        observers.forEach { notificationCenter.removeObserver($0) }
        observers.removeAll()
    }

    public func refresh() {
        guard !isPolling else { return }
        timer?.invalidate()
        timer = nil
        isPolling = true
        let fetch = fetchUsage
        Task {
            let result = await fetch()
            isPolling = false
            switch result {
            case .success(let new):
                snapshot = new
                try? FileManager.default.createDirectory(
                    at: cacheURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                new.save(to: cacheURL)
                consecutiveFailures = 0
                lastCheckFailed = false
                message = nil
                onChange?()
            case .failure(ToolError.cliNotFound):
                fail("agy CLI not found")
            case .failure(CommandLineTool.Failure.timedOut):
                fail("agy timed out")
            case .failure:
                fail("agy returned no usage. Try running: agy usage")
            }
            if pendingWakeRefresh {
                pendingWakeRefresh = false
                scheduleNextPoll(after: wakeDelay)
            } else {
                scheduleNextPoll(after: Self.nextPollInterval(consecutiveFailures: consecutiveFailures))
            }
        }
    }

    public func headlinePercent(at now: Date) -> Int? {
        let gemini = snapshot.groups.first { $0.name?.localizedCaseInsensitiveContains("gemini") == true }
        let fiveHour = gemini?.limits.first { $0.id == "gemini-5h" || $0.name == "5-hour" }
            ?? snapshot.groups.flatMap(\.limits).first { $0.id == "gemini-5h" }
        return fiveHour?.displayPercent(at: now)
    }

    static func nextPollInterval(consecutiveFailures: Int) -> TimeInterval {
        guard consecutiveFailures >= 2 else { return pollInterval }
        let exponent = min(consecutiveFailures - 1, 4)
        return min(pollInterval * pow(2.0, Double(exponent)), maxBackoffInterval)
    }

    private func handleWake() {
        if isPolling {
            pendingWakeRefresh = true
        } else {
            scheduleNextPoll(after: wakeDelay)
        }
    }

    private func scheduleNextPoll(after interval: TimeInterval) {
        guard isStarted else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = min(5, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fail(_ text: String) {
        consecutiveFailures += 1
        lastCheckFailed = true
        message = text
        onChange?()
    }

    private static let defaultFetcher: Fetcher = {
        guard let agy = CommandLineTool.locate("agy") else {
            return .failure(ToolError.cliNotFound)
        }
        return await Task.detached(priority: .utility) {
            Result {
                let output = try CommandLineTool.run(agy, ["usage", "--json"],
                                                     in: FileManager.default.temporaryDirectory)
                return try AntigravityParser.parse(output, now: Date())
            }
        }.value
    }
}
