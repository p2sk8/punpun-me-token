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
    public private(set) var isStale = true
    public private(set) var message: String?
    public var onChange: (() -> Void)?

    private let bundleID: String
    private static let pollInterval: TimeInterval = 60
    private let cacheURL: URL
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isPolling = false

    public init(directory: URL = AppPaths.dataDirectory, bundleID: String = "com.google.antigravity") {
        self.bundleID = bundleID
        cacheURL = directory.appendingPathComponent("antigravity.json")
    }

    public func start() {
        if let data = try? Data(contentsOf: cacheURL),
           let saved = try? JSONDecoder().decode(UsageSnapshot.self, from: data) {
            snapshot = saved
        }
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self, bundleID] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == bundleID else { return }
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    public func refresh() {
        guard isRunning else {
            fail("Antigravity is closed")
            return
        }
        guard let agy = CommandLineTool.locate("agy") else {
            fail("agy CLI not found")
            return
        }
        guard !isPolling else { return }
        isPolling = true
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { 
                    let output = try CommandLineTool.run(agy, ["usage", "--json"],
                                                         in: FileManager.default.temporaryDirectory)
                    return try AntigravityParser.parse(output, now: Date())
                }
            }.value
            isPolling = false
            switch result {
            case .success(let new):
                snapshot = new
                new.save(to: cacheURL)
                if isRunning {
                    isStale = false
                    message = nil
                    onChange?()
                } else {
                    fail("Antigravity is closed")
                }
            case .failure(CommandLineTool.Failure.timedOut):
                fail("agy timed out")
            case .failure:
                fail("agy returned no usage. Try running: agy usage")
            }
        }
    }

    public func headlinePercent(at now: Date) -> Int? {
        let gemini = snapshot.groups.first { $0.name?.localizedCaseInsensitiveContains("gemini") == true }
        let fiveHour = gemini?.limits.first { $0.id == "gemini-5h" || $0.name == "5-hour" }
            ?? snapshot.groups.flatMap(\.limits).first { $0.id == "gemini-5h" }
        return fiveHour?.displayPercent(at: now)
    }

    private var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func fail(_ text: String) {
        isStale = true
        message = text
        onChange?()
    }

}
