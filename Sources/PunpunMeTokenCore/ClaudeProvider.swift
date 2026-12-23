import Foundation

/// Parses the file written by scripts/statusline.sh.
public enum ClaudeParser {
    private struct File: Decodable {
        struct Window: Decodable {
            let used_percentage: Double?
            let resets_at: Double?
        }
        let five_hour: Window?
        let seven_day: Window?
        let updated_at: Double?
    }

    public static func parse(_ data: Data) throws -> UsageSnapshot {
        let file = try JSONDecoder().decode(File.self, from: data)
        func limit(_ id: String, _ name: String, _ window: File.Window?) -> UsageLimit {
            UsageLimit(id: id, name: name, usedPercent: window?.used_percentage,
                       resetsAt: window?.resets_at.map(Date.init(timeIntervalSince1970:)))
        }
        return UsageSnapshot(
            groups: [UsageGroup(id: "claude", name: nil, limits: [
                limit("five_hour", "5-hour", file.five_hour),
                limit("seven_day", "Weekly", file.seven_day),
            ])],
            updatedAt: file.updated_at.map(Date.init(timeIntervalSince1970:)))
    }

    public static let empty = UsageSnapshot(
        groups: [UsageGroup(id: "claude", name: nil, limits: [
            UsageLimit(id: "five_hour", name: "5-hour", usedPercent: nil, resetsAt: nil),
            UsageLimit(id: "seven_day", name: "Weekly", usedPercent: nil, resetsAt: nil),
        ])], updatedAt: nil)
}

@MainActor
public final class ClaudeProvider: UsageProvider {
    public let name = "Claude"
    public let shortName = "C"
    public private(set) var snapshot = ClaudeParser.empty
    public let isStale = false
    public private(set) var message: String?
    public var onChange: (() -> Void)?

    private let directory: URL
    private var watcher: DispatchSourceFileSystemObject?

    public init(directory: URL = AppPaths.dataDirectory) {
        self.directory = directory
    }

    public func start() {
        watch()
        refresh()
    }

    public func refresh() {
        if watcher == nil { watch() }
        do {
            snapshot = try ClaudeParser.parse(Data(contentsOf: directory.appendingPathComponent("claude.json")))
            message = nil
        } catch CocoaError.fileReadNoSuchFile {
            snapshot = ClaudeParser.empty
            message = "Waiting for Claude Code in a terminal"
        } catch {
            message = "Could not read claude.json"
        }
        onChange?()
    }

    public func headlinePercent(at now: Date) -> Int? {
        snapshot.groups.first?.limits.first { $0.id == "five_hour" }?.displayPercent(at: now)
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
                self.refresh()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }
}
