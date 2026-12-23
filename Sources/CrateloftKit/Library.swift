import Foundation

public struct OffloadRecord: Codable, Sendable, Identifiable, Hashable {
    public var id: String { app.bundleID }
    public var app: AppInfo
    public var tag: Int
    public var date: Date
    public var archive: String
    public var archiveBytes: Int64
    public var originalBytes: Int64
    public var location: String
    /// Where the app sat in the Dock before it left.
    public var dock: DockSlot?

    public init(app: AppInfo, tag: Int, date: Date, archive: String, archiveBytes: Int64, originalBytes: Int64, location: String, dock: DockSlot? = nil) {
        self.app = app; self.tag = tag; self.date = date; self.archive = archive
        self.archiveBytes = archiveBytes; self.originalBytes = originalBytes; self.location = location; self.dock = dock
    }

    public var reachable: Bool { FileManager.default.fileExists(atPath: archive) }
}

public struct TrashMove: Codable, Sendable, Hashable {
    public var from: String
    public var to: String
    /// Moved as root, so it goes back as root.
    public var admin: Bool?
    public init(from: String, to: String, admin: Bool = false) { self.from = from; self.to = to; self.admin = admin ? true : nil }
    public var inTrash: Bool { FileManager.default.fileExists(atPath: to) }
}

public struct HistoryEntry: Codable, Sendable, Identifiable, Hashable {
    public var id = UUID()
    public var date: Date
    public var apps: [AppInfo]
    public var moves: [TrashMove]
    public var bytes: Int64
    public var fileCount: Int
    public var mode: Mode?
    /// Trash moves per bundle ID. Older entries only have the flat `moves` list.
    public var perApp: [String: [TrashMove]]?
    /// Bundle IDs put back or restored since.
    public var returned: [String]?
    /// Dock positions by bundle ID, for apps that were kept in the Dock.
    public var dock: [String: DockSlot]?

    public init(date: Date, apps: [AppInfo], moves: [TrashMove], bytes: Int64, fileCount: Int,
                mode: Mode = .uninstall, perApp: [String: [TrashMove]]? = nil) {
        self.date = date; self.apps = apps; self.moves = moves; self.bytes = bytes; self.fileCount = fileCount
        self.mode = mode; self.perApp = perApp
    }

    public var kind: Mode { mode ?? .uninstall }

    public func moves(for id: String) -> [TrashMove] {
        if let m = perApp?[id] { return m }
        return moves.filter { owner(of: $0) == id }
    }

    /// Entries saved before `perApp` existed keep one flat list. Every path Crateloft moves is named
    /// after the app's bundle ID, Team ID or name, so the owner can be read back from the path.
    public func owner(of mv: TrashMove) -> String? {
        if apps.count == 1 { return apps[0].bundleID }
        if let a = apps.first(where: { $0.path == mv.from }) { return a.bundleID }
        var name = (mv.from as NSString).lastPathComponent
        if name == "Data" { name = ((mv.from as NSString).deletingLastPathComponent as NSString).lastPathComponent }
        let l = name.lowercased()
        if let a = apps.filter({ l == $0.bundleID.lowercased() || l.hasPrefix($0.bundleID.lowercased() + ".") })
            .max(by: { $0.bundleID.count < $1.bundleID.count }) { return a.bundleID }
        let flat = l.filter { !$0.isWhitespace }
        if let a = apps.first(where: { app in
            let n = app.name.lowercased().filter { !$0.isWhitespace }
            return flat == n || flat.hasPrefix(n + ".")
        }) { return a.bundleID }
        if let a = apps.first(where: { $0.teamID.map { l.hasPrefix($0.lowercased() + ".") } ?? false }) { return a.bundleID }
        return nil
    }

    public func isReturned(_ id: String) -> Bool { returned?.contains(id) ?? false }

    public func inTrash(_ id: String) -> Bool { !isReturned(id) && moves(for: id).contains(where: \.inTrash) }

    public var canPutBack: Bool { kind == .uninstall && apps.contains { inTrash($0.bundleID) } }

    public mutating func markReturned(_ ids: some Sequence<String>) {
        returned = Array(Set(returned ?? []).union(ids)).sorted()
    }
}

public struct Library: Codable, Sendable {
    public var offloaded: [OffloadRecord] = []
    public var history: [HistoryEntry] = []
    public var tagNext = 1
    public init() {}

    public static var folder: String { FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/Crateloft" }
    public static var archives: String { folder + "/Offloaded.noindex" }
    public static var work: String { folder + "/Work.noindex" }
    static var file: String { folder + "/library.json" }

    public static func load() -> Library {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let data = FileManager.default.contents(atPath: file), let lib = try? d.decode(Library.self, from: data) else { return Library() }
        return lib
    }

    public func save() throws {
        try FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        try e.encode(self).write(to: URL(fileURLWithPath: Self.file), options: .atomic)
    }
}

/// Where archives go. A folder on an external drive frees the space for real.
public enum Destination {
    public static func name(of folder: String) -> String {
        let parts = (folder as NSString).pathComponents
        let onVolume = parts.count > 2 && parts[1] == "Volumes"
        var url = URL(fileURLWithPath: folder)
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
        if onVolume, url.pathComponents.count < 3 { return parts[2] }
        let a = try? url.resourceValues(forKeys: [.volumeIdentifierKey, .volumeLocalizedNameKey])
        let b = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeIdentifierKey])
        if let x = a?.volumeIdentifier as? NSObject, let y = b?.volumeIdentifier as? NSObject, x.isEqual(y) { return "This Mac" }
        return a?.volumeLocalizedName ?? (onVolume ? parts[2] : "This Mac")
    }
}
