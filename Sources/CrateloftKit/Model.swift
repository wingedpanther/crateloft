import Foundation

public enum AppSource: String, Codable, Sendable { case appStore = "App Store", homebrew = "Homebrew", download = "Download", apple = "Apple" }

public struct AppInfo: Codable, Sendable, Identifiable, Hashable {
    public var id: String { bundleID }
    public var path: String
    public var bundleID: String
    public var name: String
    public var version: String
    public var teamID: String?
    public var source: AppSource
    public var sandboxed: Bool
    public var locked: Bool
    public var ownedByRoot: Bool
    public var lastUsed: Date?
    public var appBytes: Int64
    public var added: Date?
    public var systemExtensions: [String]
    public var networkExtensions: [String]
    public var privilegedHelpers: [String]
    /// Configured by a management (MDM) profile.
    public var managed: Bool?

    public init(path: String, bundleID: String, name: String, version: String, teamID: String? = nil, source: AppSource = .download,
                sandboxed: Bool = false, locked: Bool = false, ownedByRoot: Bool = false, lastUsed: Date? = nil, appBytes: Int64 = 0, added: Date? = nil,
                systemExtensions: [String] = [], networkExtensions: [String] = [], privilegedHelpers: [String] = []) {
        self.path = path; self.bundleID = bundleID; self.name = name; self.version = version; self.teamID = teamID
        self.source = source; self.sandboxed = sandboxed; self.locked = locked; self.ownedByRoot = ownedByRoot
        self.lastUsed = lastUsed; self.appBytes = appBytes; self.added = added; self.systemExtensions = systemExtensions
        self.networkExtensions = networkExtensions; self.privilegedHelpers = privilegedHelpers
    }

    public var isManaged: Bool { managed ?? false }

    public func daysSinceUse(now: Date = Date()) -> Int? {
        lastUsed.map { Int(now.timeIntervalSince($0) / 86_400) }
    }

    public func unused(days: Int = 90, now: Date = Date()) -> Bool {
        if locked { return false }
        if let d = daysSinceUse(now: now) { return d >= days }
        guard let added else { return false }
        return now.timeIntervalSince(added) >= Double(days) * 86_400
    }
}

public enum MatchLevel: Int, Codable, Sendable, Comparable {
    case bundleID = 1, teamID = 2, name = 3
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum FileKind: String, Codable, Sendable, CaseIterable {
    case app, data, settings, caches, background
}

public struct FoundItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String { path }
    public var path: String
    public var kind: FileKind
    public var level: MatchLevel
    public var bytes: Int64
    public var needsAdmin: Bool
    /// Other installed apps from the same developer that may use this item too.
    public var sharedWith: [String]?
    public init(path: String, kind: FileKind, level: MatchLevel, bytes: Int64, needsAdmin: Bool = false, sharedWith: [String]? = nil) {
        self.path = path; self.kind = kind; self.level = level; self.bytes = bytes; self.needsAdmin = needsAdmin; self.sharedWith = sharedWith
    }
    public var mightBelong: Bool { level == .name }
}

public enum Mode: String, Codable, Sendable { case offload, uninstall }

public struct Plan: Sendable {
    public var app: AppInfo
    public var items: [FoundItem]
    public var included: Set<String>
    public init(app: AppInfo, items: [FoundItem], mode: Mode, packCaches: Bool = false) {
        self.app = app; self.items = items
        included = Set(items.filter { !$0.mightBelong && !(mode == .offload && !packCaches && $0.kind == .caches) }.map(\.path))
    }
    public var chosen: [FoundItem] { items.filter { included.contains($0.path) } }
    public var bytes: Int64 { chosen.reduce(0) { $0 + max($1.bytes, 0) } }
    public var unmeasured: Bool { chosen.contains { $0.bytes < 0 } }
    public var needsAdmin: Bool { chosen.contains(where: \.needsAdmin) }
}

public enum Blocker: String, Codable, Sendable {
    case systemExtension = "system extension", networkExtension = "network extension", privilegedHelper = "privileged helper", managed = "management profile"
}

public func offloadBlockers(_ app: AppInfo, found: [FoundItem]) -> [Blocker] {
    var b: [Blocker] = []
    if app.isManaged { b.append(.managed) }
    if !app.systemExtensions.isEmpty { b.append(.systemExtension) }
    if !app.networkExtensions.isEmpty { b.append(.networkExtension) }
    if !app.privilegedHelpers.isEmpty || found.contains(where: { $0.path.hasPrefix("/Library/PrivilegedHelperTools/") || $0.path.hasPrefix("/Library/LaunchDaemons/") }) {
        b.append(.privilegedHelper)
    }
    return b
}

public struct CrateloftError: Error, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ d: String) { description = d }
}
