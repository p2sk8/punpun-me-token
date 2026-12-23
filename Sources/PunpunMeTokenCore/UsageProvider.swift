import Foundation

public struct UsageLimit: Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// Percent used, 0-100. nil means unknown, which is never the same as 0.
    public let usedPercent: Double?
    public let resetsAt: Date?

    public init(id: String, name: String, usedPercent: Double?, resetsAt: Date?) {
        self.id = id
        self.name = name
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    /// Whole percent to display, or nil when unknown or when the window has already reset.
    public func displayPercent(at now: Date) -> Int? {
        guard let usedPercent, usedPercent.isFinite else { return nil }
        if let resetsAt, resetsAt <= now { return nil }
        return Int(min(max(usedPercent, 0), 100).rounded())
    }
}

public struct UsageGroup: Codable, Equatable, Identifiable {
    public let id: String
    /// nil when the provider has only one group.
    public let name: String?
    public let limits: [UsageLimit]

    public init(id: String, name: String?, limits: [UsageLimit]) {
        self.id = id
        self.name = name
        self.limits = limits
    }
}

public struct UsageSnapshot: Codable, Equatable {
    public var groups: [UsageGroup]
    public var updatedAt: Date?

    public init(groups: [UsageGroup], updatedAt: Date?) {
        self.groups = groups
        self.updatedAt = updatedAt
    }
}

@MainActor
public protocol UsageProvider: AnyObject {
    var name: String { get }
    /// One-letter prefix used in the menu bar.
    var shortName: String { get }
    var snapshot: UsageSnapshot { get }
    var isStale: Bool { get }
    /// Short explanation shown when there is a problem or no data yet.
    var message: String? { get }
    var onChange: (() -> Void)? { get set }

    func start()
    func refresh()
    /// Percent shown in the menu bar, or nil when unknown.
    func headlinePercent(at now: Date) -> Int?
}

public enum UsageLevel: Equatable {
    case normal, warning, critical

    public init(percent: Int) {
        switch percent {
        case ..<70: self = .normal
        case ..<90: self = .warning
        default: self = .critical
        }
    }
}

public enum UsageFormat {
    public static func percent(_ value: Int?) -> String {
        value.map { "\($0)%" } ?? "–"
    }

    /// Clamped, because converting an out-of-range Double to Int crashes.
    private static func wholeSeconds(from start: Date, to end: Date) -> Int {
        let seconds = end.timeIntervalSince(start)
        return seconds.isNaN ? 0 : Int(min(max(seconds, -1e10), 1e10))
    }

    public static func countdown(to date: Date?, now: Date) -> String {
        guard let date else { return "No reset time given" }
        let seconds = wholeSeconds(from: now, to: date)
        guard seconds > 0 else { return "Window reset, waiting for new data" }
        let minutes = max(1, seconds / 60)
        let (d, h, m) = (minutes / 1440, minutes % 1440 / 60, minutes % 60)
        if d > 0 { return "Resets in \(d)d \(h)h" }
        if h > 0 { return "Resets in \(h)h \(m)m" }
        return "Resets in \(m)m"
    }

    public static func updated(_ date: Date?, now: Date) -> String {
        guard let date else { return "Never updated" }
        let minutes = max(0, wholeSeconds(from: date, to: now) / 60)
        if minutes < 1 { return "Updated just now" }
        if minutes < 60 { return "Updated \(minutes) min ago" }
        if minutes < 1440 { return "Updated \(minutes / 60) hr ago" }
        return "Updated \(minutes / 1440)d ago"
    }
}

public enum AppPaths {
    /// Shared with scripts/statusline.sh, which writes claude.json here.
    public static let dataDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".punpun-me-token", isDirectory: true)
}

extension UsageSnapshot {
    /// Saves the snapshot so that only the current user can read it.
    func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
