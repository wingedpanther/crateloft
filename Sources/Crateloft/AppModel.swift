import SwiftUI
import AppKit
import CrateloftKit

enum Screen: Hashable { case apps, offloaded, history, entry(UUID), done }
enum Filter: String, CaseIterable { case all = "All", unused = "Unused 90 days", largest = "Largest", background = "Runs in background", appStore = "App Store", homebrew = "Homebrew" }
enum SortKey { case name, source, lastOpened, size }

enum RowStatus: Equatable {
    case waiting, working(String, Double), done(String), skipped(String)
}

struct DoneInfo {
    var mode: Mode
    var apps: [AppInfo]
    var removed: Int64
    var packed: Int64
    var files: Int
    var tags: [Int]
    var skipped: [String]
    var historyID: UUID?
}

struct Toast: Equatable { var id = UUID(); var text: String }

/// A copy of an offloaded app is installed again. Restore asks before touching it.
struct RestoreAsk: Equatable {
    var id: String
    var installed: AppInfo
}

struct QuitAsk {
    var name: String
    var answer: CheckedContinuation<Bool, Never>?
}

@MainActor @Observable
final class AppModel {
    var apps: [AppInfo] = []
    var found: [String: [FoundItem]] = [:]
    var scanning = true
    var screen: Screen = .apps
    var selection: Set<String> = []
    var filter: Filter = .all
    var sort: (key: SortKey, ascending: Bool) = (.name, true)
    var query = ""
    var library = Library.load()
    var free = Sys.freeBytes()
    var fullDiskAccess = Permissions.fullDiskAccess
    var onboarded = UserDefaults.standard.bool(forKey: "onboarded")
    var skippedAccess = UserDefaults.standard.bool(forKey: "skippedAccess") {
        didSet { UserDefaults.standard.set(skippedAccess, forKey: "skippedAccess") }
    }
    var previewPastGate = false
    var showOnboarding: Bool { !previewPastGate && (!onboarded || (!fullDiskAccess && !skippedAccess)) }
    var restoreAsk: RestoreAsk?

    var sheetMode: Mode?
    var plans: [String: Plan] = [:]
    var focus: String?
    var showPaths = false

    var busy = false
    var status: [String: RowStatus] = [:]
    var batchTitle = ""
    var batchProgress = 0.0
    var stopRequested = false
    var done: DoneInfo?
    var notice: String?
    var toast: Toast?
    var quitAsk: QuitAsk?
    var restoring: Set<String> = []
    var historyPick: Set<String> = []
    var mountTick = 0
    /// Bytes from Crateloft's uninstalls still sitting in the Trash.
    var trashBytes: Int64 = 0

    let flights = Flights()

    // Settings
    var archiveFolder = UserDefaults.standard.string(forKey: "archiveFolder") ?? Library.archives {
        didSet { UserDefaults.standard.set(archiveFolder, forKey: "archiveFolder") }
    }
    var keepArchives = UserDefaults.standard.bool(forKey: "keepArchives") {
        didSet { UserDefaults.standard.set(keepArchives, forKey: "keepArchives") }
    }
    var packCaches = UserDefaults.standard.bool(forKey: "packCaches") {
        didSet { UserDefaults.standard.set(packCaches, forKey: "packCaches") }
    }
    var flightsAlways = UserDefaults.standard.bool(forKey: "flightsAlways") {
        didSet { UserDefaults.standard.set(flightsAlways, forKey: "flightsAlways"); flights.ignoreReduceMotion = flightsAlways }
    }
    var recentFolders: [String] = UserDefaults.standard.stringArray(forKey: "recentFolders") ?? [] {
        didSet { UserDefaults.standard.set(recentFolders, forKey: "recentFolders") }
    }

    var engine: Engine { var e = Engine(); e.archives = archiveFolder; e.admin = HelperAdmin(); return e }
    /// Crateloft's privileged helper. When it's on, admin steps need no password.
    var helper = HelperService.status
    func refreshHelper() { let s = HelperService.status; if s != helper { helper = s } }
    func turnHelperOn() { helper = HelperService.turnOn() }
    func turnHelperOff() { HelperService.turnOff(); helper = HelperService.status }
    var destination: String { _ = mountTick; return Destination.name(of: archiveFolder) }
    var destinationMissing: Bool {
        _ = mountTick
        let parts = (archiveFolder as NSString).pathComponents
        return parts.count > 2 && parts[1] == "Volumes" && !FileManager.default.fileExists(atPath: "/Volumes/" + parts[2])
    }
    let ownID = Bundle.main.bundleIdentifier ?? "io.github.wingedpanther.crateloft"

    init() {
        flights.ignoreReduceMotion = flightsAlways
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mountTick += 1 }
            }
        }
    }

    func say(_ text: String) {
        let t = Toast(text: text)
        withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : T.out) { toast = t }
        AccessibilityNotification.Announcement(text).post()
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if toast?.id == t.id { withAnimation(.timingCurve(0.32, 0, 0.67, 0, duration: 0.2)) { toast = nil } }
        }
    }

    func refreshAccess() {
        let now = Permissions.fullDiskAccess
        if now != fullDiskAccess { fullDiskAccess = now; if now { Task { await scan() } } }
    }

    func scan() async {
        scanning = apps.isEmpty
        let own = ownID
        let list = await Task.detached { AppScanner.scan().filter { $0.bundleID != own } }.value
        apps = list
        scanning = false
        free = Sys.freeBytes()
        refreshTrash()
        for a in list { IconCache.shared.remember(a.path) }
        await withTaskGroup(of: (String, [FoundItem]).self) { group in
            var it = list.makeIterator()
            func next() -> Bool {
                guard let a = it.next() else { return false }
                group.addTask { (a.bundleID, FileFinder().find(a, otherApps: list)) }
                return true
            }
            for _ in 0..<6 { _ = next() }
            while let (id, items) = await group.next() { found[id] = items; _ = next() }
        }
    }

    /// Trash moves count against free space until the Trash is emptied, so the sidebar says how much is waiting there.
    func refreshTrash() {
        let paths = library.history.filter { $0.kind == .uninstall }.flatMap { h in
            h.apps.filter { h.inTrash($0.bundleID) }.flatMap { h.moves(for: $0.bundleID) }.filter(\.inTrash).map(\.to)
        }
        Task {
            trashBytes = await Task.detached { Set(paths).reduce(Int64(0)) { $0 + FileFinder.size($1) } }.value
            free = Sys.freeBytes()
        }
    }

    func bytes(_ a: AppInfo) -> Int64 { found[a.bundleID]?.reduce(0) { $0 + max($1.bytes, 0) } ?? max(a.appBytes, 0) }
    func runsInBackground(_ a: AppInfo) -> Bool { found[a.bundleID]?.contains { $0.kind == .background } ?? false }
    func unused(_ a: AppInfo) -> Bool { !Sys.isRunning(a.bundleID) && a.unused() }
    func badge(_ a: AppInfo) -> String? {
        if a.locked { return "Part of macOS" }
        if a.isManaged { return "Managed" }
        if !a.networkExtensions.isEmpty { return "Network extension" }
        if !a.systemExtensions.isEmpty { return "System extension" }
        if runsInBackground(a) { return "Runs in background" }
        return nil
    }

    func count(_ f: Filter) -> Int? {
        switch f {
        case .all, .largest: return nil
        case .unused: return apps.filter(unused).count
        case .background: return apps.filter(runsInBackground).count
        case .appStore: return apps.filter { $0.source == .appStore }.count
        case .homebrew: return apps.filter { $0.source == .homebrew }.count
        }
    }

    var visible: [AppInfo] {
        var v = apps
        switch filter {
        case .all, .largest: break
        case .unused: v = v.filter(unused)
        case .background: v = v.filter(runsInBackground)
        case .appStore: v = v.filter { $0.source == .appStore }
        case .homebrew: v = v.filter { $0.source == .homebrew }
        }
        if !query.isEmpty { v = v.filter { $0.name.localizedCaseInsensitiveContains(query) } }
        let key = filter == .largest ? SortKey.size : sort.key
        let asc = filter == .largest ? false : sort.ascending
        v.sort { a, b in
            let r: Bool
            switch key {
            case .name: r = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .source: r = a.source.rawValue < b.source.rawValue
            case .lastOpened: r = (a.lastUsed ?? .distantPast) < (b.lastUsed ?? .distantPast)
            case .size: r = bytes(a) < bytes(b)
            }
            return asc ? r : !r
        }
        return v
    }

    var unusedApps: [AppInfo] { apps.filter(unused) }
    var selected: [AppInfo] { apps.filter { selection.contains($0.bundleID) } }

    func toggle(_ a: AppInfo) {
        guard !a.locked, !busy else { return }
        if selection.contains(a.bundleID) { selection.remove(a.bundleID) } else { selection.insert(a.bundleID) }
    }

    /// Ticks the apps one after another, 55 ms apart.
    func selectInTurn(_ list: [AppInfo]) {
        if flights.reduceMotion { withAnimation(.easeOut(duration: 0.14)) { selection.formUnion(list.map(\.bundleID)) }; return }
        Task {
            for a in list where !selection.contains(a.bundleID) {
                withAnimation(.easeOut(duration: 0.14)) { _ = selection.insert(a.bundleID) }
                try? await Task.sleep(for: .milliseconds(55))
            }
        }
    }

    func setSort(_ k: SortKey) {
        if filter == .largest { filter = .all }
        sort = sort.key == k ? (k, !sort.ascending) : (k, k == .name)
    }

    func go(_ s: Screen) {
        guard !busy, !showOnboarding else { return }
        if sheetMode != nil { closeSheet() }
        historyPick = []
        withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : T.out) { screen = s; notice = nil }
    }

    // MARK: archive folder

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Offload here"
        p.message = "Choose a folder for offloaded apps. A folder on an external drive frees the most space."
        guard p.runModal() == .OK, let url = p.url else { return }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            notice = "Crateloft can't write to \(url.lastPathComponent). Choose another folder."
            return
        }
        useFolder(url.path)
    }

    func useFolder(_ path: String) {
        archiveFolder = path
        if path != Library.archives { recentFolders = Array(([path] + recentFolders.filter { $0 != path }).prefix(3)) }
        say("Offloads now go to \(Destination.name(of: path))")
    }

    // MARK: review sheet

    func openSheet(_ mode: Mode) {
        let sel = selected
        guard !sel.isEmpty else { return }
        plans = [:]
        var missing: [AppInfo] = []
        let caches = packCaches
        for a in sel {
            if let items = found[a.bundleID] { plans[a.bundleID] = makePlan(a, items, mode) } else { missing.append(a) }
        }
        focus = sel.first?.bundleID
        withAnimation(flights.reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.65, 0, 0.35, 1, duration: 0.36)) { sheetMode = mode }
        let all = apps
        for a in missing {
            Task {
                let items = await Task.detached { FileFinder().find(a, otherApps: all) }.value
                found[a.bundleID] = items
                if sheetMode == mode { plans[a.bundleID] = makePlan(a, items, mode) }
            }
        }
    }

    /// Folders Crateloft couldn't look inside (no Full Disk Access) stay unticked: moving them would stall on a macOS prompt.
    func makePlan(_ a: AppInfo, _ items: [FoundItem], _ mode: Mode) -> Plan {
        var p = Plan(app: a, items: items, mode: mode, packCaches: packCaches)
        p.included.subtract(items.filter { $0.bytes < 0 }.map(\.path))
        return p
    }

    func closeSheet() {
        withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : .timingCurve(0.32, 0, 0.67, 0, duration: 0.24)) { sheetMode = nil }
    }

    func reason(_ a: AppInfo, _ mode: Mode) -> String? {
        guard let p = plans[a.bundleID] else { return "Measuring…" }
        if mode == .offload, !offloadBlockers(a, found: p.items).isEmpty { return "Can't be offloaded" }
        if mode == .offload, destinationMissing { return "\(destination) isn't connected" }
        if p.needsAdmin { return helper == .on ? "Needs admin, the helper handles it" : "Asks for your password" }
        if Sys.isRunning(a.bundleID) { return "Quits first" }
        return nil
    }

    func eligible(_ a: AppInfo, _ mode: Mode) -> Bool {
        guard let p = plans[a.bundleID] else { return false }
        if mode == .uninstall { return true }
        return offloadBlockers(a, found: p.items).isEmpty && !destinationMissing
    }

    func notes(_ a: AppInfo, _ mode: Mode) -> [(stop: Bool, title: String, text: String)] {
        var n: [(Bool, String, String)] = []
        let p = plans[a.bundleID]
        let blockers = offloadBlockers(a, found: p?.items ?? [])
        if mode == .offload, blockers.contains(.managed) {
            n.append((true, "\(a.name) can't be offloaded", "Your organisation manages it with a profile, which may reinstall or reconfigure it while it's away. You can uninstall it instead."))
        } else if mode == .offload, !blockers.isEmpty {
            n.append((true, "\(a.name) can't be offloaded", "It adds a \(blockers[0].rawValue) to macOS, which can't be packed safely. You can uninstall it instead."))
        }
        let unseen = p?.items.filter { $0.bytes < 0 }.count ?? 0
        if unseen > 0 {
            n.append((false, "Crateloft can't see inside \(unseen) folder\(unseen == 1 ? "" : "s")", "Without Full Disk Access, \(a.name)'s sandbox folders stay where they are. Allow it in System Settings › Privacy & Security to include them."))
        }
        if mode == .offload, destinationMissing {
            n.append((true, "\(destination) isn't connected", "Offloads go to a folder on \(destination). Connect it, or choose This Mac under Offload to in the sidebar."))
        }
        if p?.needsAdmin == true, helper != .on {
            n.append((false, "macOS will ask for your password", "Some of \(a.name)'s files belong to the system, so moving them needs an administrator. Crateloft asks once, when it gets to \(a.name). Set up the helper in Settings to skip this."))
        }
        let others = AppScanner.otherCopies(of: a)
        if !others.isEmpty {
            n.append((false, "Another copy of \(a.name) is on this Mac", "It's in \((others[0] as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~")). macOS may open that copy while this one is away."))
        }
        if Sys.isRunning(a.bundleID) {
            n.append((false, "\(a.name) is open", "Crateloft will quit it first. If it doesn't quit within 10 seconds, Crateloft asks before forcing it."))
        }
        return n
    }

    var sheetTotals: (removed: Int64, packed: Int64, apps: Int, files: Int) {
        guard let m = sheetMode else { return (0, 0, 0, 0) }
        let ok = selected.filter { eligible($0, m) }
        let removed = ok.reduce(Int64(0)) { $0 + (plans[$1.bundleID]?.bytes ?? 0) }
        return (removed, m == .offload ? Int64(Double(removed) * 0.45) : 0, ok.count, ok.reduce(0) { $0 + (plans[$1.bundleID]?.chosen.count ?? 0) })
    }

    // MARK: batch

    func run() {
        guard let mode = sheetMode, !busy else { return }
        let items = selected.filter { eligible($0, mode) }
        closeSheet()
        guard !items.isEmpty else { return }
        busy = true; stopRequested = false; filter = .all; query = ""
        status = Dictionary(uniqueKeysWithValues: items.map { ($0.bundleID, RowStatus.waiting) })
        let engine = self.engine
        Task {
            var removed: Int64 = 0, packed: Int64 = 0, files = 0
            var doneApps: [AppInfo] = [], tags: [Int] = [], skipped: [String] = []
            var perApp: [String: [TrashMove]] = [:]
            let total = items.reduce(Int64(0)) { $0 + (plans[$1.bundleID]?.bytes ?? 0) }
            var finished: Int64 = 0
            for (i, a) in items.enumerated() {
                if stopRequested { break }
                guard let plan = plans[a.bundleID] else { continue }
                batchTitle = "\(mode == .offload ? "Offloading" : "Uninstalling") \(i + 1) of \(items.count)"
                let base = finished
                IconCache.shared.save(a.path, id: a.bundleID)
                let report: @Sendable (Phase, Double) -> Void = { phase, v in
                    Task { @MainActor in
                        let label: String
                        switch phase {
                        case .quitting: label = "Quitting…"
                        case .packing: label = "Packing \(Int(v * 100))%"
                        case .checking: label = "Checking archive"
                        case .removing: label = mode == .offload ? "Removing originals" : "Moving to the Trash"
                        default: label = "Working"
                        }
                        self.status[a.bundleID] = .working(label, v)
                        let share = phase == .packing ? v * 0.7 : phase == .checking ? 0.7 + v * 0.25 : phase == .removing ? 0.95 + v * 0.05 : 0
                        self.batchProgress = Double(base) / Double(max(total, 1)) + share * Double(plan.bytes) / Double(max(total, 1))
                    }
                }
                var forced = false
                while true {
                    do {
                        if mode == .offload {
                            let tag = library.tagNext
                            let rec = try await Task.detached { try engine.offload(plan, tag: tag, progress: report) }.value
                            library.tagNext += 1
                            library.offloaded.removeAll { $0.id == rec.id }
                            library.offloaded.insert(rec, at: 0)
                            packed += rec.archiveBytes; tags.append(tag)
                            status[a.bundleID] = .done("Packed")
                        } else {
                            let mv = try await Task.detached { try engine.uninstall(plan, progress: report) }.value
                            perApp[a.bundleID] = mv
                            status[a.bundleID] = .done("In the Trash")
                        }
                        removed += plan.bytes; files += plan.chosen.count; doneApps.append(a)
                        flights.launch(a, to: mode == .offload ? .offloaded : .history)
                    } catch EngineError.stillRunning where !forced {
                        status[a.bundleID] = .working("Waiting for you", 0)
                        let force = await withCheckedContinuation { c in quitAsk = QuitAsk(name: a.name, answer: c) }
                        quitAsk = nil
                        if force {
                            forced = true
                            let id = a.bundleID
                            await Task.detached { Sys.forceQuit(id) }.value
                            continue
                        }
                        status[a.bundleID] = .skipped("Still open, skipped")
                        skipped.append(a.name)
                    } catch let e as EngineError {
                        status[a.bundleID] = .skipped(describe(e))
                        skipped.append(a.name)
                    } catch {
                        status[a.bundleID] = .skipped("\(error)")
                        skipped.append(a.name)
                    }
                    break
                }
                finished += plan.bytes
                batchProgress = Double(finished) / Double(max(total, 1))
            }
            var historyID: UUID?
            if !doneApps.isEmpty {
                // One Dock restart for the whole batch. The slots let restore put each icon back where it was.
                let byPath = Dock.remove(doneApps.map(\.path))
                var slots: [String: DockSlot] = [:]
                for a in doneApps { if let s = byPath[a.path] { slots[a.bundleID] = s } }
                for (id, s) in slots { if let i = library.offloaded.firstIndex(where: { $0.id == id }) { library.offloaded[i].dock = s } }
                var h = HistoryEntry(date: Date(), apps: doneApps, moves: perApp.values.flatMap { $0 }, bytes: removed, fileCount: files,
                                     mode: mode, perApp: mode == .uninstall ? perApp : nil)
                h.dock = slots.isEmpty ? nil : slots
                library.history.insert(h, at: 0); historyID = h.id
            }
            try? library.save()
            // Let the last icon land before rows close up.
            try? await Task.sleep(for: .milliseconds(flights.reduceMotion ? 300 : 700))
            let gone = Set(doneApps.map(\.bundleID))
            withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : T.move) {
                apps.removeAll { gone.contains($0.bundleID) }
                selection.subtract(gone)
            }
            flights.flown.subtract(gone)
            refreshTrash()
            busy = false
            status = [:]
            if !doneApps.isEmpty || !skipped.isEmpty {
                done = DoneInfo(mode: mode, apps: doneApps, removed: removed, packed: packed, files: files, tags: tags, skipped: skipped, historyID: historyID)
                try? await Task.sleep(for: .milliseconds(flights.reduceMotion ? 0 : 260))
                withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : T.scene) { screen = .done }
            }
        }
    }

    func answerQuit(_ force: Bool) { quitAsk?.answer?.resume(returning: force); quitAsk = nil }

    func describe(_ e: EngineError) -> String {
        switch e {
        case .stillRunning: return "Still open, skipped"
        case .blocked(let b): return b.contains(.managed) ? "Managed, can't be offloaded" : "Can't be offloaded"
        case .adminCancelled: return "No password given, skipped"
        case .adminFailed: return "macOS refused, nothing removed"
        case .clash: return "Already on this Mac"
        case .verifyFailed: return "Archive check failed, nothing removed"
        case .needsFullDiskAccess: return "Needs Full Disk Access"
        case .noSpace(let place): return "Not enough room on \(place)"
        case .driveMissing(let place): return "\(place) isn't connected"
        }
    }

    // MARK: restore, put back

    func undoDone() {
        guard let d = done, let id = d.historyID else { return }
        let ids = Set(d.apps.map(\.bundleID))
        withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : T.scene) { screen = .apps; done = nil }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            await giveBack(entry: id, ids: ids, from: d.mode == .offload ? .offloaded : .history)
        }
    }

    /// Restores or puts back the picked apps of one history entry.
    func giveBack(entry id: UUID, ids: Set<String>, from: Screen) async {
        guard let h = library.history.first(where: { $0.id == id }) else { return }
        let picked = h.apps.filter { ids.contains($0.bundleID) }
        var back: [String] = [], failed: [String] = [], slots: [DockSlot] = []
        for a in picked {
            let ok: Bool
            var slot = h.dock?[a.bundleID]
            if h.kind == .offload {
                guard let r = library.offloaded.first(where: { $0.id == a.bundleID }) else { continue }
                slot = r.dock ?? slot
                ok = await restore(r, from: from, quiet: true, dock: false)
            } else {
                ok = await putBack(a, moves: h.moves(for: a.bundleID), from: from)
            }
            if ok { back.append(a.bundleID); if let slot { slots.append(slot) } } else { failed.append(a.name) }
        }
        Dock.restore(slots)
        if let i = library.history.firstIndex(where: { $0.id == id }) { library.history[i].markReturned(back) }
        try? library.save()
        historyPick.subtract(back)
        refreshTrash()
        if !back.isEmpty {
            let names = picked.filter { back.contains($0.bundleID) }.map(\.name)
            say(names.count == 1 ? "\(names[0]) is back in Applications" : "\(names.count) apps are back in Applications")
        }
        if !failed.isEmpty, notice == nil { notice = "\(failed.joined(separator: ", ")) couldn't be brought back. The files may have left the Trash." }
    }

    /// An installed copy of the app, at its old place or anywhere else macOS knows about.
    func installedCopy(_ r: OffloadRecord) -> AppInfo? {
        if FileManager.default.fileExists(atPath: r.app.path) { return try? AppScanner.inspect(URL(fileURLWithPath: r.app.path)) }
        return AppScanner.otherCopies(of: r.app).first.flatMap { try? AppScanner.inspect(URL(fileURLWithPath: $0)) }
    }

    enum Placement { case usual, keepInstalled, replaceInstalled, folder(String) }

    @discardableResult
    func restore(_ r: OffloadRecord, replacing: Bool = false, from: Screen = .offloaded, quiet: Bool = false, dock: Bool = true,
                 placement: Placement = .usual) async -> Bool {
        if case .usual = placement, !replacing, let copy = installedCopy(r) {
            restoreAsk = RestoreAsk(id: r.id, installed: copy)
            if screen != .offloaded { notice = "\(r.app.name) is installed again. Restore it from Offloaded to choose what to keep." }
            return false
        }
        restoreAsk = nil
        var replace = replacing, skipApp = false, folder: String?
        switch placement {
        case .usual: break
        case .keepInstalled: replace = true; skipApp = true
        case .replaceInstalled:
            replace = true
            if let copy = installedCopy(r), copy.path != r.app.path {
                do { try FileManager.default.trashItem(at: URL(fileURLWithPath: copy.path), resultingItemURL: nil) }
                catch { notice = "Crateloft couldn't move the installed \(copy.name) to the Trash. Quit it and try again."; return false }
            }
        case .folder(let f): folder = f
        }
        let engine = self.engine
        let keep = keepArchives
        restoring.insert(r.id)
        defer { restoring.remove(r.id) }
        do {
            let (skip, dir) = (skipApp, folder)
            let path = try await Task.detached { try engine.restore(r, replacing: replace, keepArchive: keep, appFolder: dir, skipApp: skip) }.value
            withAnimation(T.move) { library.offloaded.removeAll { $0.id == r.id } }
            if let i = library.history.firstIndex(where: { $0.kind == .offload && $0.apps.contains { $0.bundleID == r.id } && !$0.isReturned(r.id) }) {
                library.history[i].markReturned([r.id])
            }
            try? library.save()
            if dock, !skipApp, folder == nil, let s = r.dock ?? library.history.first(where: { $0.dock?[r.id] != nil })?.dock?[r.id] { Dock.restore([s]) }
            if skipApp {
                if !quiet { say("\(r.app.name)'s settings and data are back") }
            } else {
                arrive(path, from: from)
                if !quiet { say(folder == nil ? "\(r.app.name) is back in Applications" : "\(r.app.name) is back, in \((folder! as NSString).lastPathComponent)") }
            }
            free = Sys.freeBytes()
            return true
        } catch EngineError.clash(let paths) {
            notice = "\(r.app.name) wasn't restored: \(paths.count == 1 ? "a file it needs" : "\(paths.count) files it needs") already exist on this Mac. Use Restore and replace to swap them out."
        } catch EngineError.driveMissing(let place) {
            notice = "\(r.app.name) is on \(place). Connect it to restore."
        } catch EngineError.adminCancelled {
            notice = "\(r.app.name) wasn't restored. Its files belong to the system, so Crateloft needs your password."
        } catch {
            notice = "\(r.app.name) wasn't restored. \(error)"
        }
        return false
    }

    func restoreElsewhere(_ r: OffloadRecord) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Restore here"
        p.message = "Choose where \(r.app.name) goes. Its settings and data go back to where they were."
        p.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Applications")
        guard p.runModal() == .OK, let url = p.url else { return }
        Task { await restore(r, placement: .folder(url.path)) }
    }

    func putBack(_ a: AppInfo, moves: [TrashMove], from: Screen) async -> Bool {
        let engine = self.engine
        do {
            let n = try await Task.detached { try engine.putBack(moves, app: a) }.value
            guard n > 0 else { return false }
            arrive(a.path, from: from)
            return true
        } catch EngineError.adminCancelled {
            notice = "\(a.name) is still in the Trash. Its files belong to the system, so Crateloft needs your password."
            return false
        } catch {
            return false
        }
    }

    /// Adds a returning app to the list and flies its icon in.
    func arrive(_ path: String, from: Screen) {
        guard let a = try? AppScanner.inspect(URL(fileURLWithPath: path)) else { return }
        IconCache.shared.forget(path)
        apps.removeAll { $0.bundleID == a.bundleID }
        flights.arriving.insert(a.bundleID)
        withAnimation(flights.reduceMotion ? .easeOut(duration: 0.18) : .timingCurve(0.65, 0, 0.35, 1, duration: 0.32)) {
            apps.append(a); apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        let all = apps
        Task {
            found[a.bundleID] = await Task.detached { FileFinder().find(a, otherApps: all) }.value
        }
        flights.bringBack(a, from: from, toList: screen == .apps)
    }

    func deleteForever(_ r: OffloadRecord) {
        try? FileManager.default.removeItem(atPath: r.archive)
        withAnimation(T.move) { library.offloaded.removeAll { $0.id == r.id } }
        try? library.save()
        say("\(r.app.name)'s archive is deleted")
    }
}
