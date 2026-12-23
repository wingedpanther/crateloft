import Foundation
import CryptoKit
@testable import CrateloftKit

final class TrashBin: @unchecked Sendable {
    let dir: String
    init(_ dir: String) { self.dir = dir }
}

struct FakeHooks: SystemHooks {
    let bin: TrashBin
    func quit(_ bundleID: String) -> Bool { true }
    func stopJobs(_ bundleID: String) {}
    func unregister(_ app: String) {}
    func register(_ app: String) {}
    func importDefaults(_ plist: String) {}
    func startAgent(_ plist: String) {}
    func trash(_ path: String) throws -> String {
        let to = bin.dir + "/" + UUID().uuidString + "-" + (path as NSString).lastPathComponent
        try Sys.move(path, to: to)
        return to
    }
}

/// Runs the root steps as the test user, so the scripts themselves get exercised.
final class FakeAdmin: AdminRunner, @unchecked Sendable {
    var calls: [[AdminOp]] = []
    var refuse = false
    /// Runs the steps the way the helper does, minus launchctl and chown, which need root.
    func run(_ ops: [AdminOp], reason: String) throws {
        calls.append(ops)
        if refuse { throw AdminError.cancelled }
        if let err = HelperOps.perform(ops, skipJobsAndOwners: true) { throw AdminError.failed(err) }
    }
}

struct Fixture {
    let root: String
    let home: String
    let apps: String
    let app: AppInfo
    let engine: Engine
    let admin = FakeAdmin()

    init(sandboxed: Bool = true) throws {
        let fm = FileManager.default
        root = NSTemporaryDirectory() + "crateloft-tests-\(UUID().uuidString)"
        home = root + "/home"
        apps = root + "/Applications"
        let id = "com.example.pebble"
        let bundle = apps + "/Pebble.app/Contents"
        try fm.createDirectory(atPath: bundle + "/MacOS", withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": "Pebble", "CFBundleShortVersionString": "2.1", "CFBundleExecutable": "Pebble"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: bundle + "/Info.plist"))
        try Data(repeating: 7, count: 40_000).write(to: URL(fileURLWithPath: bundle + "/MacOS/Pebble"))
        chmod(bundle + "/MacOS/Pebble", 0o755)
        try fm.createSymbolicLink(atPath: bundle + "/Current", withDestinationPath: "MacOS")

        let lib = home + "/Library"
        for d in ["Preferences", "Application Support/Pebble", "Caches/\(id)", "Containers/\(id)/Data/Library/Prefs", "LaunchAgents", "Application Support/Other"] {
            try fm.createDirectory(atPath: lib + "/" + d, withIntermediateDirectories: true)
        }
        try PropertyListSerialization.data(fromPropertyList: ["theme": "dark", "count": 42], format: .binary, options: 0)
            .write(to: URL(fileURLWithPath: lib + "/Preferences/\(id).plist"))
        try "history".write(toFile: lib + "/Application Support/Pebble/history.db", atomically: true, encoding: .utf8)
        try Data(repeating: 1, count: 5000).write(to: URL(fileURLWithPath: lib + "/Caches/\(id)/blob"))
        try "shell".write(toFile: lib + "/Containers/\(id)/.com.apple.containermanagerd.metadata.plist", atomically: true, encoding: .utf8)
        try "clips".write(toFile: lib + "/Containers/\(id)/Data/Library/Prefs/clips.sqlite", atomically: true, encoding: .utf8)
        try "agent".write(toFile: lib + "/LaunchAgents/\(id).plist", atomically: true, encoding: .utf8)
        setxattr(lib + "/Application Support/Pebble/history.db", "com.example.tag", "blue", 4, 0, 0)

        app = try AppScanner.inspect(URL(fileURLWithPath: apps + "/Pebble.app"))
        let bin = TrashBin(root + "/Trash")
        try fm.createDirectory(atPath: bin.dir, withIntermediateDirectories: true)
        let key = SymmetricKey(size: .bits256)
        var e = Engine(archives: root + "/Offloaded.noindex", work: root + "/Work.noindex", home: home, key: { key }, hooks: FakeHooks(bin: bin), admin: admin)
        e.canReadContainers = { true }
        engine = e
    }

    var finder: FileFinder { FileFinder(home: home, systemRoot: root + "/system", canReadContainers: true) }

    func plan(_ mode: Mode) -> Plan { Plan(app: app, items: finder.find(app, otherApps: []), mode: mode) }

    /// The same plan with the app bundle marked as root-owned.
    func adminPlan(_ mode: Mode) -> Plan {
        let items = finder.find(app, otherApps: []).map { var i = $0; if i.kind == .app { i.needsAdmin = true }; return i }
        return Plan(app: app, items: items, mode: mode)
    }

    func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        let en = FileManager.default.enumerator(atPath: root)
        while let p = en?.nextObject() as? String {
            guard !p.hasPrefix("Offloaded.noindex"), !p.hasPrefix("Work.noindex"), !p.hasPrefix("Trash"), !p.hasPrefix("home/.Trash") else { continue }
            let full = root + "/" + p
            out[p] = Walker.sha256(full) ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: full)).map { "link:" + $0 } ?? "dir"
        }
        return out
    }

    func cleanup() { try? Sys.remove(root) }
}
