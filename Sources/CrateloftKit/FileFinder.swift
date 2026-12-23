import Foundation

public struct FileFinder: Sendable {
    public var home: String
    public var systemRoot: String
    public var canReadContainers: Bool

    public init(home: String = FileManager.default.homeDirectoryForCurrentUser.path, systemRoot: String = "",
                canReadContainers: Bool = Permissions.fullDiskAccess) {
        self.home = home; self.systemRoot = systemRoot; self.canReadContainers = canReadContainers
    }

    func isProtected(_ path: String) -> Bool {
        path.hasPrefix(home + "/Library/Containers/") || path.hasPrefix(home + "/Library/Group Containers/")
    }

    var places: [(String, FileKind, Bool)] {
        let user: [(String, FileKind)] = [
            ("Library/Application Support", .data), ("Library/Containers", .data), ("Library/Group Containers", .data),
            ("Library/HTTPStorages", .data), ("Library/WebKit", .data), ("Library/Cookies", .data),
            ("Library/Preferences", .settings), ("Library/Saved Application State", .settings),
            ("Library/Caches", .caches), ("Library/Logs", .caches), ("Library/LaunchAgents", .background)]
        let system: [(String, FileKind)] = [
            ("/Library/Application Support", .data), ("/Library/Preferences", .settings), ("/Library/Caches", .caches),
            ("/Library/LaunchAgents", .background), ("/Library/LaunchDaemons", .background), ("/Library/PrivilegedHelperTools", .background)]
        return user.map { ("\(home)/\($0.0)", $0.1, false) } + system.map { (systemRoot + $0.0, $0.1, true) }
    }

    static let generic: Set<String> = ["apple", "com", "org", "net", "io", "app", "apps", "macos", "mac", "google", "microsoft", "adobe", "github"]

    public func find(_ app: AppInfo, otherApps: [AppInfo]) -> [FoundItem] {
        var out = [FoundItem(path: app.path, kind: .app, level: .bundleID, bytes: app.appBytes >= 0 ? app.appBytes : Self.size(app.path), needsAdmin: app.ownedByRoot)]
        let id = app.bundleID.lowercased()
        let name = app.name.lowercased().filter { !$0.isWhitespace }
        let vendor = id.split(separator: ".").dropFirst().first.map(String.init) ?? ""
        let team = app.teamID?.lowercased()
        let others = otherApps.filter { $0.bundleID != app.bundleID }
        let otherIDs = others.map { $0.bundleID.lowercased() }
        let otherNames = Set(others.map { $0.name.lowercased().filter { !$0.isWhitespace } })

        for (dir, kind, system) in places {
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for e in entries {
                let l = e.lowercased()
                let stem = ["plist", "savedstate", "binarycookies"].reduce(l) { s, ext in s.hasSuffix("." + ext) ? String(s.dropLast(ext.count + 1)) : s }
                var level: MatchLevel?
                if stem == id || stem.hasPrefix(id + ".") { level = .bundleID }
                else if let team, team.count >= 6, stem == team || stem.hasPrefix(team + ".") { level = .teamID }
                else if name.count >= 4, stem.filter({ !$0.isWhitespace }) == name { level = .name }
                else if vendor.count >= 4, !Self.generic.contains(vendor), stem == vendor { level = .name }
                guard var level else { continue }
                // A Team ID match is shared by every app from that developer (Office's group containers,
                // for example). While another of them is installed, it only might belong to this one.
                var shared: [String]?
                if level == .teamID, let team {
                    let siblings = others.filter { $0.teamID?.lowercased() == team }.map(\.name)
                    if !siblings.isEmpty { level = .name; shared = siblings.sorted() }
                }
                if level == .bundleID, otherIDs.contains(where: { $0 != id && stem.hasPrefix($0) && $0.count > id.count }) { continue }
                if level == .teamID, otherIDs.contains(where: { stem.hasSuffix("." + $0) || stem.contains("." + $0 + ".") }) { continue }
                if level == .name, otherNames.contains(stem) || otherIDs.contains(where: { $0.split(separator: ".").contains(Substring(stem)) }) { continue }
                let full = "\(dir)/\(e)"
                let bytes = !canReadContainers && isProtected(full) ? -1 : Self.size(full)
                let item = FoundItem(path: full, kind: kind, level: level, bytes: bytes, needsAdmin: system && !FileManager.default.isWritableFile(atPath: dir), sharedWith: shared)
                out.append(item)
            }
        }
        return out
    }

    public static func size(_ path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true { return Int64(v.totalFileAllocatedSize ?? 0) }
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) else { return 0 }
        var t: Int64 = 0
        for case let f as URL in en { t += Int64((try? f.resourceValues(forKeys: keys).totalFileAllocatedSize) ?? 0) }
        return t
    }

    public static func movable(_ item: FoundItem, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        if item.path.hasPrefix(home + "/Library/Containers/"), FileManager.default.fileExists(atPath: item.path + "/Data") { return item.path + "/Data" }
        return item.path
    }
}
