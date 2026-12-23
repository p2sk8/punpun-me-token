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
        guard let agy = AgyCommand.locate() else {
            fail("agy CLI not found")
            return
        }
        guard !isPolling else { return }
        isPolling = true
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try AntigravityParser.parse(AgyCommand.usage(agy), now: Date()) }
            }.value
            isPolling = false
            switch result {
            case .success(let new):
                snapshot = new
                save(new)
                if isRunning {
                    isStale = false
                    message = nil
                    onChange?()
                } else {
                    fail("Antigravity is closed")
                }
            case .failure(AgyCommand.Failure.timedOut):
                fail("agy timed out")
            case .failure:
                fail("agy returned no usage. Try running: agy usage")
            }
        }
    }

    public func headlinePercent(at now: Date) -> Int? {
        snapshot.groups.flatMap(\.limits).compactMap { $0.displayPercent(at: now) }.max()
    }

    private var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func fail(_ text: String) {
        isStale = true
        message = text
        onChange?()
    }

    private func save(_ snapshot: UsageSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}

/// Runs the official Antigravity CLI. This app opens no network connections itself.
enum AgyCommand {
    enum Failure: Error { case timedOut, exit(Int32) }

    static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
            .map(URL.init(fileURLWithPath:))
    }

    static func usage(_ executable: URL, timeout: TimeInterval = 30) throws -> Data {
        // A file, not a pipe: a background child of agy could hold a pipe open forever.
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("punpun-me-token-\(UUID().uuidString).json")
        FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        let process = Process()
        process.executableURL = executable
        process.arguments = ["usage", "--json"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            throw Failure.timedOut
        }
        guard process.terminationStatus == 0 else { throw Failure.exit(process.terminationStatus) }
        return try Data(contentsOf: output)
    }
}
