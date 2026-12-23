import SwiftUI
import AppKit
import CrateloftKit

enum Snapshot {
    @MainActor static func scheduleIfAsked(_ model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["CRATELOFT_SNAPSHOT"] else { return }
        let steps = (env["CRATELOFT_STEPS"] ?? "apps").split(separator: ",").map(String.init)
        Task { @MainActor in
            let t0 = Date()
            while model.scanning { try? await Task.sleep(for: .milliseconds(100)) }
            FileHandle.standardError.write("scan took \(String(format: "%.1f", Date().timeIntervalSince(t0)))s\n".data(using: .utf8)!)
            try? await Task.sleep(for: .seconds(Double(env["CRATELOFT_WAIT"] ?? "1") ?? 1))
            for (i, step) in steps.enumerated() {
                switch step {
                case "offloaded": model.screen = .offloaded
                case "history": model.screen = .history
                case "apps": model.screen = .apps
                case "unused": model.selection = Set(model.unusedApps.map(\.bundleID))
                case "sheet-offload": model.openSheet(.offload)
                case "sheet-uninstall": model.openSheet(.uninstall)
                case "past-gate": model.previewPastGate = true
                case "trash-demo": model.trashBytes = 3_200_000_000
                case "restore-ask":
                    // In-memory only: an offloaded record for an app that's installed, as if it was reinstalled.
                    if let a = model.apps.first {
                        var old = a; old.version = "4.0.0"
                        model.library.offloaded = [OffloadRecord(app: old, tag: 43, date: Date(), archive: "/nowhere.crateloft", archiveBytes: 210_000_000,
                                                                 originalBytes: 524_000_000, location: "This Mac")]
                        model.screen = .offloaded
                        model.restoreAsk = RestoreAsk(id: a.bundleID, installed: a)
                    }
                case "toast": model.say("Recovery key copied to the clipboard")
                case "demo-history": demoHistory(model)
                case "entry": if let h = model.library.history.first { model.go(.entry(h.id)) }
                case "pick": if let h = model.library.history.first { model.historyPick = Set(h.apps.prefix(2).map(\.bundleID)) }
                case "quit-ask": model.busy = true; model.screen = .apps; model.quitAsk = QuitAsk(name: "Moss Mail", answer: nil)
                case "carrier":
                    model.screen = .apps
                    if let a = model.visible.dropFirst(3).first { model.flights.launch(a, to: .offloaded) }
                    FileHandle.standardError.write("carriers in flight: \(model.flights.carriers.count)\n".data(using: .utf8)!)
                // In-memory states for screenshots. Nothing here touches files or the saved library.
                case "onboarding": model.previewPastGate = false; model.onboarded = false
                case "progress":
                    let picks = Array(model.visible.prefix(3))
                    model.screen = .apps
                    model.selection = Set(picks.map(\.bundleID))
                    model.busy = true
                    model.batchTitle = "Offloading 3 apps"
                    model.batchProgress = 0.46
                    if picks.count == 3 {
                        model.status = [picks[0].bundleID: .done("Packed"), picks[1].bundleID: .working("Packing", 0.62), picks[2].bundleID: .waiting]
                    }
                case "idle": model.busy = false; model.status = [:]; model.selection = []
                case "done":
                    let picks = Array(model.visible.prefix(3))
                    model.done = DoneInfo(mode: .offload, apps: picks, removed: 4_200_000_000, packed: 1_700_000_000, files: 38,
                                          tags: [41, 42, 43], skipped: [], historyID: nil)
                    model.screen = .done
                case "demo-offloaded":
                    let picks = Array(model.visible.prefix(3))
                    let places = ["This Mac", "This Mac", "Backup Drive"]
                    model.library.offloaded = picks.enumerated().map { i, a in
                        OffloadRecord(app: a, tag: 41 + i, date: Date().addingTimeInterval(-86_400 * Double(3 + i * 9)),
                                      archive: i == 2 ? "/Volumes/Backup Drive/Crateloft/\(a.name).crateloft" : a.path,
                                      archiveBytes: [180_000_000, 640_000_000, 1_100_000_000][i],
                                      originalBytes: [420_000_000, 1_500_000_000, 2_300_000_000][i], location: places[i])
                    }
                    model.screen = .offloaded
                case "settings":
                    // The Settings scene won't open without a menu click, so host the same view in a plain window.
                    let w = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 520, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                    w.title = "Settings"
                    w.contentView = NSHostingView(rootView: SettingsView().environment(model))
                    w.setContentSize(w.contentView!.fittingSize)
                    w.isReleasedWhenClosed = false
                    w.orderFront(nil)
                case "coffee":
                    let w = NSWindow(contentRect: CGRect(x: 240, y: 240, width: 380, height: 480), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                    w.title = "Buy me a coffee"
                    w.contentView = NSHostingView(rootView: CoffeeView())
                    w.setContentSize(w.contentView!.fittingSize)
                    w.isReleasedWhenClosed = false
                    w.orderFront(nil)
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                default:
                    if step.hasPrefix("select:") { model.selection = Set(step.dropFirst(7).split(separator: "+").map(String.init)) }
                    if step.hasPrefix("wait:") { try? await Task.sleep(for: .seconds(Double(step.dropFirst(5)) ?? 1)) }
                    if step.hasPrefix("focus:") { model.focus = String(step.dropFirst(6)) }
                    if step == "main-screen", let w = ScreenLayer.window, let m = NSScreen.screens.first {
                        w.setFrameOrigin(CGPoint(x: m.frame.midX - w.frame.width / 2, y: m.visibleFrame.midY - w.frame.height / 2))
                    }
                    if step == "trash-where" {
                        print("trash estimate", DockTrash.estimate().map { "\($0)" } ?? "nil", "ax", DockTrash.viaAccessibility().map { "\($0)" } ?? "nil",
                              "window", ScreenLayer.window.map { "\($0.frame)" } ?? "nil")
                    }
                    if step.hasPrefix("fly-trash:") {
                        // Flies the icon to the Dock Trash without touching the app; the row stays hidden until quit.
                        let id = String(step.dropFirst(10))
                        let visible = model.apps.filter { r in model.flights.rows["apps/" + r.bundleID].map { model.flights.list.intersects($0) } ?? false }
                        let pick = id == "first" ? visible.dropFirst(2).first : model.apps.first(where: { $0.bundleID == id })
                        if let a = pick { model.flights.launch(a, to: .history) }
                        if let c = model.flights.screenCarriers.last { print("screen flight", pick?.name ?? "", c.from, "->", c.to) } else { print("no screen flight") }
                    }
                }
                try? await Task.sleep(for: .milliseconds(step == "carrier" ? 330 : 900))
                let win = step == "coffee"
                    ? NSApp.windows.first(where: { $0.isVisible && $0.title == "Buy me a coffee" })
                    : step == "settings"
                    ? NSApp.windows.first(where: { $0.isVisible && $0 !== ScreenLayer.window && !($0 is NSPanel) && $0.frame.width > 200 })
                    : NSApp.windows.first(where: { $0.isVisible })
                guard let v = win?.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)-\(i)-\(step.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "+", with: "_")).png"))
            }
            if env["CRATELOFT_QUIT"] != nil { NSApp.terminate(nil) }
        }
    }

    /// In-memory history for captures. Never saved: nothing in this path calls Library.save().
    @MainActor static func demoHistory(_ m: AppModel) {
        let picks = Array(m.apps.prefix(3))
        guard picks.count == 3 else { return }
        // Points "to" at the installed app so the row reads as In the Trash. Put back skips it, since "from" still exists.
        let fake = { (a: AppInfo) in [TrashMove(from: a.path, to: a.path)] }
        var h = HistoryEntry(date: Date().addingTimeInterval(-3600), apps: picks, moves: [], bytes: 1_400_000_000, fileCount: 14,
                             perApp: Dictionary(uniqueKeysWithValues: picks.map { ($0.bundleID, fake($0)) }))
        h.markReturned([picks[2].bundleID])
        let o = HistoryEntry(date: Date().addingTimeInterval(-86_400 * 2), apps: [picks[1]], moves: [], bytes: 600_000_000, fileCount: 5, mode: .offload)
        m.library.history = [h, o]
    }

}
