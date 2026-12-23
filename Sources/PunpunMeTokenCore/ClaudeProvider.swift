import AppKit
import Foundation

public enum ClaudeParser {
    public enum ParseError: Error, Equatable { case unsuccessful, noUsageData }

    // MARK: statusLine hook

    private struct HookFile: Decodable {
        struct Window: Decodable {
            let used_percentage: Double?
            let resets_at: Double?
        }
        let five_hour: Window?
        let seven_day: Window?
        let updated_at: Double?
    }

    /// Parses the file written by scripts/statusline.sh.
    public static func parse(_ data: Data) throws -> UsageSnapshot {
        let file = try JSONDecoder().decode(HookFile.self, from: data)
        func reading(_ window: HookFile.Window?) -> Reading {
            Reading(used: window?.used_percentage,
                    resetsAt: window?.resets_at.map(Date.init(timeIntervalSince1970:)))
        }
        return snapshot(fiveHour: reading(file.five_hour), weekly: reading(file.seven_day),
                        updatedAt: file.updated_at.map(Date.init(timeIntervalSince1970:)))
    }

    // MARK: /usage

    private struct CommandOutput: Decodable {
        let is_error: Bool?
        let result: String?
    }

    /// Parses `claude -p "/usage" --output-format json`. The numbers are plain text
    /// (wording taken from Claude Code 2.1.353), so anything unexpected is unknown.
    public static func parseUsageCommand(_ data: Data, now: Date) throws -> UsageSnapshot {
        let output = try JSONDecoder().decode(CommandOutput.self, from: data)
        guard output.is_error == false, let text = output.result else { throw ParseError.unsuccessful }
        let lines = text.components(separatedBy: .newlines)
        let fiveHour = reading(lines, prefix: "Current session:", now: now)
        let weekly = reading(lines, prefix: "Current week (all models):", now: now)
        guard fiveHour.used != nil || weekly.used != nil else { throw ParseError.noUsageData }
        return snapshot(fiveHour: fiveHour, weekly: weekly, updatedAt: now)
    }

    private static func reading(_ lines: [String], prefix: String, now: Date) -> Reading {
        guard let line = lines.first(where: { $0.hasPrefix(prefix) }),
              let match = line.dropFirst(prefix.count).firstMatch(of: #/^\s*(\d+(?:\.\d+)?)% used\b/#),
              let used = Double(match.1) else { return Reading() }
        guard line.contains("resets") else { return Reading(used: used) }
        // Without a readable reset time we could not tell when the number expires.
        guard let reset = line.firstMatch(of: #/resets (.+?) \(([^()]+)\)\s*$/#),
              let date = resetDate(String(reset.1), zone: String(reset.2), now: now) else { return Reading() }
        return Reading(used: used, resetsAt: date)
    }

    /// Reads "Dec 23 at 5:30pm" or "Dec 27 at 11am". The year is not given.
    private static func resetDate(_ text: String, zone: String, now: Date) -> Date? {
        guard let timeZone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let year = calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        for format in ["yyyy MMM d 'at' h:mma", "yyyy MMM d 'at' ha"] {
            formatter.dateFormat = format
            let dates = [year - 1, year, year + 1].compactMap { formatter.date(from: "\($0) \(text)") }
            if let nearest = dates.min(by: {
                abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now))
            }) { return nearest }
        }
        return nil
    }

    // MARK: Shared

    private struct Reading {
        var used: Double?
        var resetsAt: Date?
    }

    private static func snapshot(fiveHour: Reading, weekly: Reading, updatedAt: Date?) -> UsageSnapshot {
        UsageSnapshot(groups: [UsageGroup(id: "claude", name: nil, limits: [
            UsageLimit(id: "five_hour", name: "5-hour", usedPercent: fiveHour.used, resetsAt: fiveHour.resetsAt),
            UsageLimit(id: "seven_day", name: "Weekly", usedPercent: weekly.used, resetsAt: weekly.resetsAt),
        ])], updatedAt: updatedAt)
    }

    public static let empty = snapshot(fiveHour: Reading(), weekly: Reading(), updatedAt: nil)

    /// Uses the newer snapshot, filling windows it does not know from the older one.
    public static func merge(_ a: UsageSnapshot, _ b: UsageSnapshot, now: Date) -> UsageSnapshot {
        let (new, old) = (a.updatedAt ?? .distantPast) >= (b.updatedAt ?? .distantPast) ? (a, b) : (b, a)
        let oldLimits = old.groups.flatMap(\.limits)
        return UsageSnapshot(groups: new.groups.map { group in
            UsageGroup(id: group.id, name: group.name, limits: group.limits.map { limit in
                guard limit.displayPercent(at: now) == nil,
                      let other = oldLimits.first(where: { $0.id == limit.id }),
                      other.displayPercent(at: now) != nil else { return limit }
                return other
            })
        }, updatedAt: new.updatedAt)
    }
}

/// Combines two official sources: the statusLine hook file, which terminal sessions update
/// after each reply, and Claude Code's `/usage` command, which also covers the desktop app.
@MainActor
public final class ClaudeProvider: UsageProvider {
    public let name = "Claude"
    public let shortName = "C"
    public private(set) var message: String?
    public var onChange: (() -> Void)?

    private static let pollInterval: TimeInterval = 60
    private static let staleAfter: TimeInterval = 300
    private let directory: URL
    private let pollsUsage: Bool
    private var hook = ClaudeParser.empty
    private var polled = ClaudeParser.empty
    private var watcher: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var isPolling = false

    public init(directory: URL = AppPaths.dataDirectory, pollsUsage: Bool = true) {
        self.directory = directory
        self.pollsUsage = pollsUsage
    }

    public var snapshot: UsageSnapshot {
        ClaudeParser.merge(polled, hook, now: Date())
    }

    public var isStale: Bool {
        snapshot.updatedAt.map { Date().timeIntervalSince($0) > Self.staleAfter } ?? true
    }

    public func start() {
        if let data = try? Data(contentsOf: cacheURL),
           let saved = try? JSONDecoder().decode(UsageSnapshot.self, from: data) {
            polled = saved
        }
        watch()
        readHookFile()
        guard pollsUsage else { return }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollIfClaudeIsRunning() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        pollIfClaudeIsRunning()
    }

    public func refresh() {
        if watcher == nil { watch() }
        readHookFile()
        if pollsUsage { poll() }
    }

    public func headlinePercent(at now: Date) -> Int? {
        snapshot.groups.first?.limits.first { $0.id == "five_hour" }?.displayPercent(at: now)
    }

    // MARK: /usage

    private var cacheURL: URL { directory.appendingPathComponent("claude-usage.json") }

    /// The desktop app, or a terminal `claude` session.
    private func pollIfClaudeIsRunning() {
        let desktop = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop")
        if !desktop.isEmpty || CommandLineTool.isRunning("claude") { poll() }
    }

    private func poll() {
        guard !isPolling else { return }
        guard let claude = CommandLineTool.locate("claude") else {
            finish("claude CLI not found")
            return
        }
        isPolling = true
        let directory = directory
        Task {
            let result = await Task.detached(priority: .utility) {
                Result {
                    // No model is called and no session is saved.
                    let output = try CommandLineTool.run(claude, [
                        "-p", "/usage", "--output-format", "json", "--no-session-persistence",
                        "--strict-mcp-config", "--setting-sources", "",
                    ], in: directory)
                    return try ClaudeParser.parseUsageCommand(output, now: Date())
                }
            }.value
            isPolling = false
            switch result {
            case .success(let new):
                polled = new
                if let data = try? JSONEncoder().encode(new) { try? data.write(to: cacheURL, options: .atomic) }
                finish(nil)
            case .failure(CommandLineTool.Failure.timedOut):
                finish("claude timed out")
            case .failure:
                finish("claude returned no usage. Try running: claude -p /usage")
            }
        }
    }

    private func finish(_ text: String?) {
        message = text
        onChange?()
    }

    // MARK: Hook file

    private func readHookFile() {
        if let data = try? Data(contentsOf: directory.appendingPathComponent("claude.json")),
           let new = try? ClaudeParser.parse(data) {
            hook = new
        }
        onChange?()
    }

    /// Watches the directory, not the file: each atomic save replaces the file.
    private func watch() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let events = self.watcher?.data, !events.isDisjoint(with: [.delete, .rename]) {
                    self.watcher?.cancel()
                    self.watcher = nil
                }
                self.readHookFile()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }
}
