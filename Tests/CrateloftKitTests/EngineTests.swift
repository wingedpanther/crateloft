import Foundation
import Testing
import CryptoKit
@testable import CrateloftKit

@Suite struct FinderTests {
    @Test func findsFilesByBundleIDAndName() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let found = f.finder.find(f.app, otherApps: [])
        let names = Set(found.map { ($0.path as NSString).lastPathComponent })
        #expect(names.contains("com.example.pebble.plist"))
        #expect(names.contains("com.example.pebble"))
        #expect(names.contains("Pebble"))
        #expect(!names.contains("Other"))
        let support = try #require(found.first { $0.path.hasSuffix("Application Support/Pebble") })
        #expect(support.mightBelong)
    }

    @Test func offloadPlanSkipsCachesAndMightBelong() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let plan = f.plan(.offload)
        #expect(!plan.chosen.contains { $0.kind == .caches })
        #expect(!plan.chosen.contains { $0.mightBelong })
        #expect(f.plan(.uninstall).chosen.contains { $0.kind == .caches })
    }

    @Test func teamFolderSharedWithSiblingIsNotTicked() throws {
        let f = try Fixture(); defer { f.cleanup() }
        var app = f.app
        app.teamID = "UBF8T346G9"
        let group = f.home + "/Library/Group Containers/UBF8T346G9.Office"
        try FileManager.default.createDirectory(atPath: group, withIntermediateDirectories: true)
        let alone = f.finder.find(app, otherApps: [])
        #expect(alone.first { $0.path == group }?.mightBelong == false)
        let word = AppInfo(path: "/x/Word.app", bundleID: "com.microsoft.Word", name: "Microsoft Word", version: "1", teamID: "UBF8T346G9")
        let item = try #require(f.finder.find(app, otherApps: [word]).first { $0.path == group })
        #expect(item.mightBelong)
        #expect(item.sharedWith == ["Microsoft Word"])
        #expect(!Plan(app: app, items: [item], mode: .uninstall).included.contains(group))
    }

    @Test func nameMatchYieldsToAnotherInstalledApp() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let other = AppInfo(path: "/x/Pebble Pro.app", bundleID: "com.other.pebble", name: "Pebble", version: "1")
        let found = f.finder.find(f.app, otherApps: [other])
        #expect(!found.contains { $0.path.hasSuffix("Application Support/Pebble") })
    }
}

@Suite struct RoundTripTests {
    @Test func offloadThenRestoreIsIdentical() throws {
        let f = try Fixture(); defer { f.cleanup() }
        var plan = f.plan(.offload)
        plan.included.formUnion(plan.items.filter(\.mightBelong).map(\.path))
        let before = f.snapshot()
        let rec = try f.engine.offload(plan, tag: 43)
        #expect(FileManager.default.fileExists(atPath: rec.archive))
        #expect(rec.archive.hasSuffix("0043.crateloft"))
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        #expect(!FileManager.default.fileExists(atPath: f.home + "/Library/Containers/com.example.pebble/Data"))
        #expect(FileManager.default.fileExists(atPath: f.home + "/Library/Containers/com.example.pebble/.com.apple.containermanagerd.metadata.plist"))
        #expect(FileManager.default.fileExists(atPath: f.home + "/Library/Caches/com.example.pebble/blob"))

        try f.engine.restore(rec)
        #expect(f.snapshot() == before)
        #expect(Walker.xattrNames(f.home + "/Library/Application Support/Pebble/history.db").contains("com.example.tag"))
        #expect(!FileManager.default.fileExists(atPath: rec.archive))
    }

    @Test func restoreRefusesToOverwrite() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let rec = try f.engine.offload(f.plan(.offload), tag: 1)
        try "fresh".write(toFile: f.home + "/Library/Preferences/com.example.pebble.plist", atomically: true, encoding: .utf8)
        #expect(throws: EngineError.self) { try f.engine.restore(rec) }
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        #expect(FileManager.default.fileExists(atPath: rec.archive))
    }

    @Test func damagedArchiveIsRefused() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let rec = try f.engine.offload(f.plan(.offload), tag: 2)
        let h = try #require(FileHandle(forUpdatingAtPath: rec.archive))
        try h.seek(toOffset: 600); h.write(Data([0, 1, 2, 3])); try h.close()
        #expect(throws: (any Error).self) { try f.engine.restore(rec) }
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
    }

    @Test func streamingCheckCatchesAMismatch() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let plan = f.plan(.offload)
        let files = plan.chosen.flatMap { Walker.records(under: FileFinder.movable($0, home: f.home)) }
        let m = Manifest(app: f.app, items: plan.chosen, roots: plan.chosen.map { FileFinder.movable($0, home: f.home) }, files: files)
        let key = SymmetricKey(size: .bits256)
        let out = f.root + "/check.crateloft"
        try Archiver.pack(m, to: out, key: key)
        #expect(try Archiver.verify(out, against: m, key: key).clean)
        var bad = m
        let i = try #require(bad.files.firstIndex { $0.type == "file" })
        bad.files[i].sha256 = String(repeating: "0", count: 64)
        bad.files.append(FileRecord(path: "/nowhere", type: "file", mode: 0o644, size: 1, mtime: 0, sha256: nil, link: nil, xattrs: []))
        let d = try Archiver.verify(out, against: bad, key: key)
        #expect(d.changed == [bad.files[i].path])
        #expect(d.missing == ["/nowhere"])
        #expect(throws: (any Error).self) { _ = try Archiver.verify(out, against: m, key: SymmetricKey(size: .bits256)) }
    }

    @Test func restoresAppElsewhereOrDataOnly() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let rec = try f.engine.offload(f.plan(.offload), tag: 20)
        var e = f.engine
        let other = f.root + "/Elsewhere"
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        let path = try e.restore(rec, keepArchive: true, appFolder: other)
        #expect(path == other + "/Pebble.app")
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        #expect(FileManager.default.fileExists(atPath: f.home + "/Library/Preferences/com.example.pebble.plist"))
        // A copy is installed again: bring back only the data, replacing what's there.
        try "fresh".write(toFile: f.home + "/Library/Preferences/com.example.pebble.plist", atomically: true, encoding: .utf8)
        e.archives = f.root + "/Offloaded.noindex"
        _ = try e.restore(rec, replacing: true, skipApp: true)
        #expect((try? String(contentsOfFile: f.home + "/Library/Preferences/com.example.pebble.plist", encoding: .utf8)) != "fresh")
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
    }

    @Test func managedAppsCantBeOffloaded() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let root = f.root + "/Managed"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try "x".write(toFile: root + "/com.example.pebble.plist", atomically: true, encoding: .utf8)
        #expect(AppScanner.managed("com.example.pebble", root: root))
        var plan = f.plan(.offload)
        plan.app.managed = true
        #expect(throws: EngineError.blocked([.managed])) { _ = try f.engine.offload(plan, tag: 21) }
    }

    @Test func blockedAppIsNotTouched() throws {
        let f = try Fixture(); defer { f.cleanup() }
        var plan = f.plan(.offload)
        plan.app.networkExtensions = ["Tunnel.appex"]
        #expect(throws: EngineError.blocked([.networkExtension])) { _ = try f.engine.offload(plan, tag: 3) }
        #expect(FileManager.default.fileExists(atPath: f.app.path))
    }

    @Test func containersNeedFullDiskAccess() throws {
        let f = try Fixture(); defer { f.cleanup() }
        var e = f.engine
        e.canReadContainers = { false }
        #expect(throws: EngineError.needsFullDiskAccess) { _ = try e.offload(f.plan(.offload), tag: 4) }
        #expect(FileManager.default.fileExists(atPath: f.app.path))
        let blind = FileFinder(home: f.home, systemRoot: f.root + "/system", canReadContainers: false).find(f.app, otherApps: [])
        #expect(blind.first { $0.path.hasSuffix("Containers/com.example.pebble") }?.bytes == -1)
    }

    @Test func uninstallThenPutBack() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let before = f.snapshot()
        let plan = f.plan(.uninstall)
        let moves = try f.engine.uninstall(plan)
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        #expect(moves.count == plan.chosen.count)
        let n = try f.engine.putBack(moves, app: f.app)
        #expect(n == moves.count)
        #expect(f.snapshot() == before)
    }
}

@Suite struct AdminTests {
    @Test func rootOwnedAppUninstallsAndComesBack() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let before = f.snapshot()
        let plan = f.adminPlan(.uninstall)
        let moves = try f.engine.uninstall(plan)
        #expect(f.admin.calls.count == 1)
        let appMove = try #require(moves.first { $0.from == f.app.path })
        #expect(appMove.admin == true)
        #expect(appMove.to == f.home + "/.Trash/Pebble.app")
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        _ = try f.engine.putBack(moves, app: f.app)
        #expect(f.admin.calls.count == 2)
        #expect(f.snapshot() == before)
    }

    @Test func refusedPasswordLeavesEverything() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let before = f.snapshot()
        f.admin.refuse = true
        #expect(throws: EngineError.adminCancelled) { _ = try f.engine.uninstall(f.adminPlan(.uninstall)) }
        #expect(throws: EngineError.adminCancelled) { _ = try f.engine.offload(f.adminPlan(.offload), tag: 9) }
        #expect(f.snapshot() == before)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: f.root + "/Offloaded.noindex")) ?? []).isEmpty)
    }

    @Test func rootOwnedAppOffloadsAndRestores() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let before = f.snapshot()
        let rec = try f.engine.offload(f.adminPlan(.offload), tag: 10)
        #expect(f.admin.calls.count == 1)
        #expect(f.admin.calls[0].contains { if case .remove(let p) = $0 { return p.hasSuffix("Pebble.app") } else { return false } })
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        try f.engine.restore(rec)
        #expect(f.admin.calls.count == 2)
        #expect(f.snapshot() == before)
    }

    @Test func trashNamesDontCollide() throws {
        let f = try Fixture(); defer { f.cleanup() }
        try FileManager.default.createDirectory(atPath: f.home + "/.Trash/Pebble.app", withIntermediateDirectories: true)
        #expect(f.engine.trashSlot(for: f.app.path, taken: []) == f.home + "/.Trash/Pebble 2.app")
        #expect(f.engine.trashSlot(for: f.app.path, taken: [f.home + "/.Trash/Pebble 2.app"]) == f.home + "/.Trash/Pebble 3.app")
    }

    @Test func quotingSurvivesOddNames() {
        #expect(Shell.q("it's") == "'it'\\''s'")
    }

    @Test func passwordRouteRunsTheSameSteps() throws {
        // The shell lines for the prompt route must do what the helper does.
        let root = NSTemporaryDirectory() + "crateloft-sh-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createDirectory(atPath: root + "/a/It's.app", withIntermediateDirectories: true)
        let ops: [AdminOp] = [.move(from: root + "/a/It's.app", to: root + "/b/c/It's.app"), .remove(path: root + "/a")]
        let (code, _) = Sys.run("/bin/sh", ["-c", (["set -e"] + ops.flatMap(\.shellLines)).joined(separator: "\n")])
        #expect(code == 0)
        #expect(FileManager.default.fileExists(atPath: root + "/b/c/It's.app"))
        #expect(!FileManager.default.fileExists(atPath: root + "/a"))
    }

    @Test func helperOnlyTouchesAppPlaces() {
        let home = "/Users/sam"
        let ok: [AdminOp] = [
            .move(from: "/Applications/Pebble.app", to: home + "/.Trash/Pebble.app"),
            .remove(path: "/Library/LaunchDaemons/com.example.pebble.plist"),
            .own(path: "/Applications/Pebble.app", owner: "0:80"),
            .stopJob(plist: "/Library/LaunchDaemons/com.example.pebble.plist", uid: 501),
        ]
        #expect(HelperPolicy.check(ok, home: home) == nil)
        let bad: [[AdminOp]] = [
            [.remove(path: "/Applications")],
            [.remove(path: "/System/Library/CoreServices/Finder.app")],
            [.remove(path: "/usr/bin/sudo")],
            [.move(from: "/Applications/../etc/sudoers", to: home + "/x")],
            [.remove(path: "/Users/other/Library/Preferences/x.plist")],
            [.remove(path: home)],
            [.own(path: "/Applications/Pebble.app", owner: "root; rm -rf /")],
            [.stopJob(plist: "/System/Library/LaunchDaemons/com.apple.x.plist", uid: 501)],
            [.move(from: "/Applications/Pebble.app", to: "/etc/Pebble.app")],
        ]
        for ops in bad { #expect(HelperPolicy.check(ops, home: home) != nil, "\(ops)") }
    }
}

@Suite struct HistoryTests {
    @Test func perAppPutBackState() throws {
        let f = try Fixture(); defer { f.cleanup() }
        let moves = try f.engine.uninstall(f.plan(.uninstall))
        let other = AppInfo(path: "/nowhere/Gone.app", bundleID: "com.example.gone", name: "Gone", version: "1")
        var h = HistoryEntry(date: Date(), apps: [f.app, other], moves: moves, bytes: 1, fileCount: moves.count,
                             perApp: [f.app.bundleID: moves, other.bundleID: [TrashMove(from: other.path, to: "/nowhere/.Trash/Gone.app")]])
        #expect(h.inTrash(f.app.bundleID))
        #expect(!h.inTrash(other.bundleID))
        #expect(h.canPutBack)
        _ = try f.engine.putBack(h.moves(for: f.app.bundleID), app: f.app)
        h.markReturned([f.app.bundleID])
        #expect(!h.inTrash(f.app.bundleID))
        #expect(!h.canPutBack)
    }

    @Test func oldEntriesSplitPerApp() {
        let gem = AppInfo(path: "/Applications/Gemini.app", bundleID: "com.google.GeminiMacOS", name: "Gemini", version: "1")
        let rei = AppInfo(path: "/Applications/ReiBoot.app", bundleID: "com.tenorshare.ReiBoot", name: "Tenorshare ReiBoot", version: "1")
        let ray = AppInfo(path: "/Applications/Raycast.app", bundleID: "com.raycast.macos", name: "Raycast", version: "1")
        let paths = ["/Applications/Gemini.app", "/u/Library/Containers/com.google.GeminiMacOS.FinderSync/Data",
                     "/u/Library/Preferences/com.google.GeminiMacOS.launcher.plist", "/Applications/ReiBoot.app",
                     "/u/Library/HTTPStorages/com.tenorshare.ReiBoot.binarycookies", "/Applications/Raycast.app", "/u/Library/Caches/unrelated"]
        let h = HistoryEntry(date: Date(), apps: [gem, rei, ray], moves: paths.map { TrashMove(from: $0, to: $0 + ".t") }, bytes: 1, fileCount: paths.count)
        #expect(h.moves(for: gem.bundleID).count == 3)
        #expect(h.moves(for: rei.bundleID).count == 2)
        #expect(h.moves(for: ray.bundleID).map(\.from) == ["/Applications/Raycast.app"])
    }

    @Test func oldEntriesStillDecode() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","date":"2026-12-20T10:00:00Z","apps":[],"moves":[{"from":"/a","to":"/b"}],"bytes":5,"fileCount":1}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let h = try d.decode(HistoryEntry.self, from: Data(json.utf8))
        #expect(h.kind == .uninstall)
        #expect(h.moves[0].admin == nil)
    }
}

@Suite struct DockTests {
    func tile(_ path: String) -> [String: Any] {
        ["tile-data": ["file-data": ["_CFURLString": URL(fileURLWithPath: path).absoluteString + "/", "_CFURLStringType": 15], "file-label": "x"],
         "tile-type": "file-tile"]
    }

    @Test func removesAndPutsBackInPlace() {
        let list = ["/Applications/A.app", "/Applications/My App.app", "/Applications/C.app", "/Applications/D.app"].map(tile)
        let (left, slots) = Dock.removing(["/Applications/My App.app", "/Applications/D.app"], from: list)
        #expect(left.compactMap(Dock.path(of:)) == ["/Applications/A.app", "/Applications/C.app"])
        #expect(slots["/Applications/My App.app"]?.index == 1)
        let back = Dock.inserting(Array(slots.values), into: left)
        #expect(back.compactMap(Dock.path(of:)) == list.compactMap(Dock.path(of:)))
        #expect(Dock.inserting(Array(slots.values), into: back).count == 4)
    }

    @Test func survivesAShorterDock() {
        let list = ["/A.app", "/B.app", "/C.app"].map(tile)
        let (_, slots) = Dock.removing(["/C.app"], from: list)
        let back = Dock.inserting(Array(slots.values), into: [tile("/A.app")])
        #expect(back.compactMap(Dock.path(of:)) == ["/A.app", "/C.app"])
    }

    @Test func writesThroughPreferences() {
        let domain = "io.github.wingedpanther.crateloft.tests.dock"
        Dock.write(["/A.app", "/B.app"].map(tile), domain)
        let slots = Dock.remove(["/B.app"], domain: domain, restart: false)
        #expect(Dock.read(domain).compactMap(Dock.path(of:)) == ["/A.app"])
        Dock.restore(Array(slots.values), domain: domain, restart: false)
        #expect(Dock.read(domain).compactMap(Dock.path(of:)) == ["/A.app", "/B.app"])
        CFPreferencesSetAppValue(Dock.key, nil, domain as CFString); CFPreferencesAppSynchronize(domain as CFString)
    }
}

@Suite struct FormatTests {
    @Test func sizesAndTags() {
        #expect(Fmt.bytes(6_400_000_000) == "6.4\u{00a0}GB")
        #expect(Fmt.bytes(812_000_000) == "812\u{00a0}MB")
        #expect(Fmt.tag(43) == "No. 0043")
        #expect(Fmt.bytes(4_096) == "4\u{00a0}KB")
        #expect(Fmt.bytes(0) == "0\u{00a0}MB")
    }

    @Test func lastOpened() {
        let now = Date()
        var a = AppInfo(path: "/x", bundleID: "x", name: "X", version: "1")
        #expect(Fmt.lastOpened(a) == "No record")
        #expect(!a.unused(now: now))
        a.added = now.addingTimeInterval(-86_400 * 120)
        #expect(a.unused(now: now))
        a.lastUsed = now.addingTimeInterval(-86_400 * 200)
        #expect(Fmt.lastOpened(a, now: now) == "6 months ago")
        a.lastUsed = now.addingTimeInterval(-86_400 * 3)
        #expect(!a.unused(now: now))
        a.lastUsed = now.addingTimeInterval(-86_400 * 200)
        a.lastUsed = now.addingTimeInterval(-86_400 * 400)
        #expect(Fmt.lastOpened(a, now: now) == "Over a year ago")
    }
}

@Suite struct RenameTests {
    @Test func libraryFolderMovesAndArchivePathsFollow() throws {
        let fm = FileManager.default
        let root = NSTemporaryDirectory() + "crateloft-mig-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: root) }
        let old = root + "/Tuck", new = root + "/Crateloft"
        try fm.createDirectory(atPath: old + "/Offloaded.noindex", withIntermediateDirectories: true)
        try "x".write(toFile: old + "/Offloaded.noindex/Pebble 0041.tuck", atomically: true, encoding: .utf8)
        var lib = Library()
        lib.offloaded = [OffloadRecord(app: AppInfo(path: "/Applications/Pebble.app", bundleID: "com.example.pebble", name: "Pebble", version: "1"),
                                       tag: 41, date: Date(), archive: old + "/Offloaded.noindex/Pebble 0041.tuck",
                                       archiveBytes: 1, originalBytes: 2, location: "This Mac"),
                         OffloadRecord(app: AppInfo(path: "/Applications/Kiln.app", bundleID: "com.example.kiln", name: "Kiln", version: "1"),
                                       tag: 42, date: Date(), archive: "/Volumes/Drive/Kiln 0042.tuck",
                                       archiveBytes: 1, originalBytes: 2, location: "Drive")]
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try e.encode(lib).write(to: URL(fileURLWithPath: old + "/library.json"))

        Migration.moveFolder(from: old, to: new)
        #expect(!fm.fileExists(atPath: old))
        #expect(fm.fileExists(atPath: new + "/Offloaded.noindex/Pebble 0041.tuck"))
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let moved = try d.decode(Library.self, from: Data(contentsOf: URL(fileURLWithPath: new + "/library.json")))
        #expect(moved.offloaded[0].archive == new + "/Offloaded.noindex/Pebble 0041.tuck")
        #expect(moved.offloaded[1].archive == "/Volumes/Drive/Kiln 0042.tuck")
    }

    @Test func existingNewFolderIsLeftAlone() throws {
        let fm = FileManager.default
        let root = NSTemporaryDirectory() + "crateloft-mig-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: root) }
        try fm.createDirectory(atPath: root + "/Tuck", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/Crateloft", withIntermediateDirectories: true)
        try "keep".write(toFile: root + "/Crateloft/note", atomically: true, encoding: .utf8)
        Migration.moveFolder(from: root + "/Tuck", to: root + "/Crateloft")
        #expect(fm.fileExists(atPath: root + "/Tuck"))
        #expect(fm.fileExists(atPath: root + "/Crateloft/note"))
    }

    @Test func archivesFromBeforeTheRenameStillOpen() throws {
        let fm = FileManager.default
        let root = NSTemporaryDirectory() + "crateloft-legacy-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: root) }
        try fm.createDirectory(atPath: root + "/.tuck", withIntermediateDirectories: true)
        let m = Manifest(app: AppInfo(path: "/Applications/Pebble.app", bundleID: "com.example.pebble", name: "Pebble", version: "1"), items: [], roots: [], files: [])
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try e.encode(m).write(to: URL(fileURLWithPath: root + "/.tuck/manifest.json"))
        #expect(try Archiver.readManifest(root: root).app.bundleID == "com.example.pebble")
    }
}
