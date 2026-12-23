import Foundation
import CryptoKit

public protocol SystemHooks: Sendable {
    func quit(_ bundleID: String) -> Bool
    func stopJobs(_ bundleID: String)
    func unregister(_ app: String)
    func register(_ app: String)
    func importDefaults(_ plist: String)
    func startAgent(_ plist: String)
    func trash(_ path: String) throws -> String
}

public struct MacHooks: SystemHooks {
    public init() {}
    public func quit(_ id: String) -> Bool { Sys.quit(id) }
    public func stopJobs(_ id: String) { Sys.stopJobs(prefix: id) }
    public func unregister(_ app: String) { Sys.unregister(app) }
    public func register(_ app: String) { Sys.register(app) }
    public func importDefaults(_ plist: String) { Sys.importDefaults(plist) }
    public func startAgent(_ plist: String) { Sys.startAgent(plist) }
    public func trash(_ path: String) throws -> String {
        var out: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &out)
        return out?.path ?? path
    }
}

public enum EngineError: Error, Sendable, Equatable {
    case stillRunning(String)
    case blocked([Blocker])
    case adminCancelled
    case adminFailed(String)
    case clash([String])
    case verifyFailed(Int)
    case needsFullDiskAccess
    case noSpace(String)
    case driveMissing(String)
}

public enum Phase: String, Sendable { case quitting, packing, checking, removing, unpacking, placing }

public struct Engine: Sendable {
    public var archives: String
    public var work: String
    public var home: String
    public var key: @Sendable () throws -> SymmetricKey
    public var hooks: SystemHooks
    public var admin: AdminRunner
    public var canReadContainers: @Sendable () -> Bool = { Permissions.fullDiskAccess }

    public init(archives: String = Library.archives, work: String = Library.work,
                home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                key: @escaping @Sendable () throws -> SymmetricKey = { try KeyStore().key() },
                hooks: SystemHooks = MacHooks(), admin: AdminRunner = MacAdmin()) {
        self.archives = archives; self.work = work; self.home = home; self.key = key; self.hooks = hooks; self.admin = admin
    }

    var trashDir: String { home + "/.Trash" }

    /// Each chosen item's path on disk, and whether moving it needs root.
    func roots(_ plan: Plan) -> [(path: String, admin: Bool)] {
        plan.chosen.map { (FileFinder.movable($0, home: home), $0.needsAdmin) }
    }

    func asAdmin(_ ops: [AdminOp], _ reason: String) throws {
        do { try admin.run(ops, reason: reason) }
        catch AdminError.cancelled { throw EngineError.adminCancelled }
        catch AdminError.failed(let m) { throw EngineError.adminFailed(m) }
    }

    func prepare(_ plan: Plan, progress: @Sendable (Phase, Double) -> Void) throws {
        let lib = home + "/Library/"
        if plan.chosen.contains(where: { $0.path.hasPrefix(lib + "Containers/") || $0.path.hasPrefix(lib + "Group Containers/") }), !canReadContainers() {
            throw EngineError.needsFullDiskAccess
        }
        progress(.quitting, 0)
        hooks.stopJobs(plan.app.bundleID)
        guard hooks.quit(plan.app.bundleID) else { throw EngineError.stillRunning(plan.app.name) }
    }

    /// A free name in the Trash for `path`, the way Finder would pick one.
    func trashSlot(for path: String, taken: Set<String>) -> String {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var n = 1
        while true {
            let candidate = n == 1 ? name : "\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)")
            let full = trashDir + "/" + candidate
            if !FileManager.default.fileExists(atPath: full), !taken.contains(full) { return full }
            n += 1
        }
    }

    public func offload(_ plan: Plan, tag: Int, progress: @escaping @Sendable (Phase, Double) -> Void = { _, _ in }) throws -> OffloadRecord {
        let blockers = offloadBlockers(plan.app, found: plan.items)
        guard blockers.isEmpty else { throw EngineError.blocked(blockers) }
        let fm = FileManager.default
        let place = Destination.name(of: archives)
        let parts = (archives as NSString).pathComponents
        if parts.count > 2, parts[1] == "Volumes", !fm.fileExists(atPath: "/Volumes/" + parts[2]) { throw EngineError.driveMissing(place) }
        if Sys.freeBytes(at: archives).free < plan.bytes / 2 { throw EngineError.noSpace(place) }
        try prepare(plan, progress: progress)
        try fm.createDirectory(atPath: archives, withIntermediateDirectories: true)
        let roots = roots(plan)
        let files = roots.flatMap { Walker.records(under: $0.path) }
        var owners: [String: String] = [:]
        for r in roots {
            var st = stat()
            if lstat(r.path, &st) == 0, st.st_uid != getuid() { owners[r.path] = "\(st.st_uid):\(st.st_gid)" }
        }
        let manifest = Manifest(app: plan.app, items: plan.chosen, roots: roots.map(\.path), files: files, owners: owners.isEmpty ? nil : owners)
        let safeName = "\(plan.app.name) \(plan.app.version)".replacingOccurrences(of: "/", with: "-")
        let out = "\(archives)/\(safeName) \(Fmt.tag(tag).replacingOccurrences(of: "No. ", with: "")).crateloft"
        let key = try self.key()
        try Archiver.pack(manifest, to: out, key: key) { progress(.packing, $0) }

        let diff: Walker.Diff
        do { diff = try Archiver.verify(out, against: manifest, key: key) { progress(.checking, $0) } }
        catch { try? fm.removeItem(atPath: out); throw EngineError.verifyFailed(1) }
        guard diff.clean else { try? fm.removeItem(atPath: out); throw EngineError.verifyFailed(diff.missing.count + diff.changed.count) }

        progress(.removing, 0)
        // Root-owned originals go first. If the password is refused, nothing has been removed.
        let privileged = roots.filter(\.admin)
        if !privileged.isEmpty {
            let lines = plan.chosen.compactMap { AdminSteps.stopJob($0.path) } + privileged.map { AdminSteps.remove($0.path) }
            do { try asAdmin(lines, "Crateloft needs your password to remove \(plan.app.name). It's packed and checked.") }
            catch { try? fm.removeItem(atPath: out); throw error }
        }
        hooks.unregister(plan.app.path)
        for r in roots where !r.admin { try Sys.remove(r.path) }
        let size = (try? fm.attributesOfItem(atPath: out)[.size] as? Int64) ?? 0
        return OffloadRecord(app: plan.app, tag: tag, date: Date(), archive: out, archiveBytes: size,
                             originalBytes: plan.bytes, location: place)
    }

    /// Puts an offloaded app back. `appFolder` places the app bundle somewhere else; `skipApp` brings
    /// back only its data and settings, for when a copy is already installed. Returns the app's path.
    @discardableResult
    public func restore(_ rec: OffloadRecord, replacing: Bool = false, keepArchive: Bool = false, appFolder: String? = nil, skipApp: Bool = false,
                        progress: @escaping @Sendable (Phase, Double) -> Void = { _, _ in }) throws -> String {
        guard rec.reachable else { throw EngineError.driveMissing(rec.location) }
        let fm = FileManager.default
        let key = try self.key()
        let stage = "\(work)/stage-\(UUID().uuidString)"
        defer { try? Sys.remove(stage) }
        try Archiver.extract(rec.archive, to: stage, key: key, total: 1000) { progress(.unpacking, $0) }
        let m = try Archiver.readManifest(root: stage)
        let diff = Walker.compare(m, root: stage)
        guard diff.clean else { throw EngineError.verifyFailed(diff.missing.count + diff.changed.count) }
        hooks.unregister(stage + m.app.path)

        let appPath = appFolder.map { $0 + "/" + (m.app.path as NSString).lastPathComponent } ?? m.app.path
        func dest(_ r: String) -> String { r == m.app.path ? appPath : r }
        let roots = m.roots.filter { !(skipApp && $0 == m.app.path) }
        let privileged = Set(m.roots.enumerated().filter { i, r in
            guard roots.contains(r) else { return false }
            if r == m.app.path, appFolder != nil { return !Self.canWrite(into: dest(r)) }
            return m.owners?[r] != nil || (i < m.items.count && m.items[i].needsAdmin) || !Self.canWrite(into: r)
        }.map(\.element))
        let clash = roots.filter { fm.fileExists(atPath: dest($0)) }
        if !clash.isEmpty, !replacing { throw EngineError.clash(clash.map(dest)) }
        if clash.contains(m.app.path) { _ = hooks.quit(m.app.bundleID) }

        progress(.placing, 0)
        var lines: [AdminOp] = []
        var taken: Set<String> = []
        for c in clash where privileged.contains(c) {
            let slot = trashSlot(for: dest(c), taken: taken); taken.insert(slot)
            lines.append(AdminSteps.move(dest(c), to: slot))
        }
        for r in roots where privileged.contains(r) {
            lines.append(AdminSteps.move(stage + r, to: dest(r)))
            if let o = m.owners?[r] { lines.append(AdminSteps.own(dest(r), o)) }
        }
        if !lines.isEmpty { try asAdmin(lines, "Crateloft needs your password to put \(m.app.name) back.") }
        for c in clash where !privileged.contains(c) { _ = try hooks.trash(dest(c)) }
        let plain = roots.filter { !privileged.contains($0) }
        for (i, r) in plain.enumerated() { try Sys.move(stage + r, to: dest(r)); progress(.placing, Double(i + 1) / Double(plain.count)) }
        for it in m.items where it.kind == .settings && it.path.hasSuffix(".plist") && it.path.hasPrefix(home + "/Library/Preferences/") {
            hooks.importDefaults(it.path)
        }
        if !skipApp { hooks.register(appPath) }
        for it in m.items where it.kind == .background && it.path.hasPrefix(home + "/Library/LaunchAgents/") { hooks.startAgent(it.path) }
        if !keepArchive { try? fm.removeItem(atPath: rec.archive) }
        return appPath
    }

    /// True when the current user can create `path` without root.
    static func canWrite(into path: String) -> Bool {
        var dir = (path as NSString).deletingLastPathComponent
        while !FileManager.default.fileExists(atPath: dir), dir != "/" { dir = (dir as NSString).deletingLastPathComponent }
        return FileManager.default.isWritableFile(atPath: dir)
    }

    public func uninstall(_ plan: Plan, progress: @escaping @Sendable (Phase, Double) -> Void = { _, _ in }) throws -> [TrashMove] {
        try prepare(plan, progress: progress)
        var moves: [TrashMove] = []
        let roots = roots(plan)
        // Root-owned items move first, so a refused password leaves the app whole.
        let privileged = roots.filter(\.admin)
        if !privileged.isEmpty {
            var lines = plan.chosen.compactMap { AdminSteps.stopJob($0.path) }
            var taken: Set<String> = []
            for r in privileged {
                let slot = trashSlot(for: r.path, taken: taken); taken.insert(slot)
                lines.append(AdminSteps.move(r.path, to: slot))
                moves.append(TrashMove(from: r.path, to: slot, admin: true))
            }
            try asAdmin(lines, "Crateloft needs your password to move \(plan.app.name) to the Trash.")
        }
        let plain = roots.filter { !$0.admin }
        for (i, r) in plain.enumerated() {
            moves.append(TrashMove(from: r.path, to: try hooks.trash(r.path)))
            progress(.removing, Double(i + 1) / Double(plain.count))
        }
        hooks.unregister(plan.app.path)
        return moves
    }

    public func putBack(_ moves: [TrashMove], app: AppInfo) throws -> Int {
        let fm = FileManager.default
        let todo = moves.filter { fm.fileExists(atPath: $0.to) && !fm.fileExists(atPath: $0.from) }
        let privileged = todo.filter { $0.admin == true }
        if !privileged.isEmpty {
            let lines = privileged.map { AdminSteps.move($0.to, to: $0.from) } + privileged.compactMap { AdminSteps.startJob($0.from) }
            try asAdmin(lines, "Crateloft needs your password to put \(app.name) back.")
        }
        for mv in todo where mv.admin != true { try Sys.move(mv.to, to: mv.from) }
        hooks.register(app.path)
        for mv in todo where mv.admin != true && mv.from.hasPrefix(home + "/Library/LaunchAgents/") { hooks.startAgent(mv.from) }
        return todo.count
    }
}
