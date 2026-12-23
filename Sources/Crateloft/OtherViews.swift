import SwiftUI
import AppKit
import CrateloftKit

struct DoneView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        if let d = m.done {
            let n = d.apps.count, s = n == 1 ? "" : "s"
            let fig = d.mode == .offload ? d.removed - d.packed : d.removed
            let (free, total) = m.free
            let low = total > 0 && Double(free) / Double(total) < 0.1
            VStack(spacing: 18) {
                Spacer()
                if n > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(format: "%.1f", Double(fig) / 1e9)).font(T.f(80, .semibold)).kerning(-2).monospacedDigit()
                        Text(d.mode == .offload ? "GB freed" : "GB in the Trash").font(T.f(32, .semibold)).foregroundStyle(T.mute)
                    }
                }
                Text(sentence(d, n: n, s: s)).font(T.f(16)).foregroundStyle(T.mute).multilineTextAlignment(.center).frame(maxWidth: 460)
                HStack(spacing: 10) {
                    if n > 0 { Button(d.mode == .offload ? (n > 1 ? "Restore them" : "Restore it") : "Put back") { m.undoDone() }.crateloftButton() }
                    Button("Done") { m.go(.apps); m.done = nil }.crateloftButton(.primary).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 8)
                if d.mode == .offload, n > 0, low, m.destination == "This Mac" {
                    HStack(spacing: 12) {
                        Image(systemName: "externaldrive").font(.system(size: 16)).foregroundStyle(T.tagInk)
                        Text("This Mac is low on space. Archives on an external drive free the whole size of each app.")
                            .font(T.small).foregroundStyle(T.tagInk).fixedSize(horizontal: false, vertical: true)
                        Button("Choose a drive…") { m.chooseFolder() }.crateloftButton(.onTag)
                    }
                    .padding(.vertical, 10).padding(.horizontal, 14)
                    .frame(maxWidth: 560)
                    .background(RoundedRectangle(cornerRadius: 8).fill(T.tag))
                    .padding(.top, 18)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }

    func sentence(_ d: DoneInfo, n: Int, s: String) -> String {
        var t: String
        if n == 0 { t = "Nothing was changed." }
        else if d.mode == .offload {
            let tags = d.tags.count > 1 ? "\(Fmt.tag(d.tags.first!)) to \(Fmt.tag(d.tags.last!).dropFirst(4))" : Fmt.tag(d.tags[0])
            t = "\(n) app\(s) filed in Offloaded as \(tags), packed into \(Fmt.bytes(d.packed)) on \(m.destination)."
        } else {
            t = "\(n) app\(s) and \(d.files) items moved to the Trash. Empty the Trash to free the space."
        }
        if !d.skipped.isEmpty { t += " Left as they were: \(d.skipped.joined(separator: ", "))." }
        return t
    }
}

struct PageHeader<Trailing: View>: View {
    var title: String
    var sub: String
    var back: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    init(title: String, sub: String, back: (() -> Void)? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title; self.sub = sub; self.back = back; self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                if let back {
                    Button(action: back) {
                        HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)); Text("History") }
                            .font(T.f(12, .medium)).foregroundStyle(T.mute).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.bottom, 4)
                    .keyboardShortcut("[", modifiers: .command)
                }
                Text(title).font(T.f(24, .semibold)).kerning(-0.24)
                Text(sub).font(T.small).foregroundStyle(T.mute).monospacedDigit()
            }
            Spacer()
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, T.gutter).padding(.top, 20).padding(.bottom, 16)
    }
}

struct EmptyState: View {
    var title: String
    var text: String
    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(T.f(15, .semibold))
            Text(text).foregroundStyle(T.mute).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct OffloadedView: View {
    @Environment(AppModel.self) private var m
    @State private var confirm: String?
    /// Delete forever asks twice: the row, then the button itself.
    @State private var armed = false

    var body: some View {
        let list = m.library.offloaded
        let _ = m.mountTick
        VStack(spacing: 0) {
            PageHeader(title: "Offloaded", sub: list.isEmpty ? "Nothing offloaded yet."
                       : "\(list.count) app\(list.count == 1 ? "" : "s") · \(Fmt.bytes(list.reduce(0) { $0 + $1.archiveBytes })) packed, encrypted. Each keeps its settings and data.")
            if let n = m.notice { NoticeBar(text: n) { m.notice = nil }.padding(.horizontal, T.gutter).padding(.bottom, 12) }
            Rectangle().fill(T.line).frame(height: 1)
            if list.isEmpty {
                EmptyState(title: "Nothing offloaded yet", text: "Offload packs an app with all its settings and data, hides it from your Mac, and restores it later exactly as it was. Tick apps in Apps and choose Offload.")
            } else {
                ScrollView { LazyVStack(spacing: 0) { ForEach(list) { r in row(r).transition(.opacity) } } }
            }
        }
        .animation(T.out, value: m.notice)
    }

    @ViewBuilder func row(_ r: OffloadRecord) -> some View {
        if let ask = m.restoreAsk, ask.id == r.id {
            let newer = ask.installed.version.compare(r.app.version, options: .numeric)
            HStack(spacing: 10) {
                AppIcon(path: ask.installed.path, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(r.app.name) \(ask.installed.version) is installed").font(T.f(13, .semibold))
                    Text(newer == .orderedDescending ? "It's newer than the offloaded \(r.app.version). Keep it and bring back only the settings and data, or replace it."
                         : newer == .orderedSame ? "It's the same version. Keep it and bring back only the settings and data, or replace it."
                         : "It's older than the offloaded \(r.app.version). Keep it and bring back only the settings and data, or replace it.")
                        .font(T.small).foregroundStyle(T.mute).lineLimit(2)
                }
                Spacer()
                Button("Cancel") { m.restoreAsk = nil }.crateloftButton(.quiet).keyboardShortcut(.cancelAction)
                Button("Keep installed app") { Task { await m.restore(r, placement: .keepInstalled) } }.crateloftButton()
                Button("Replace it") { Task { await m.restore(r, placement: .replaceInstalled) } }.crateloftButton()
            }
            .frame(minHeight: T.rowH).padding(.horizontal, T.gutter).padding(.vertical, 6)
            .background(T.tag.opacity(0.35))
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        } else if confirm == r.id {
            HStack(spacing: 10) {
                Text("Delete \(r.app.name)'s archive for good?").font(T.f(13, .semibold))
                Text(armed ? "Last check. Its settings and data go too." : "Its settings and data go with it. This can't be undone.").foregroundStyle(T.mute)
                Spacer()
                Button("Cancel") { confirm = nil; armed = false }.crateloftButton().keyboardShortcut(.cancelAction)
                Button(armed ? "Yes, delete \(r.app.name)" : "Delete forever") {
                    if armed { confirm = nil; armed = false; m.deleteForever(r) } else { withAnimation(.easeOut(duration: 0.12)) { armed = true } }
                }
                .crateloftButton(.danger)
            }
            .frame(height: T.rowH).padding(.horizontal, T.gutter)
            .background(T.danger.opacity(0.09))
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        } else {
            let away = !r.reachable
            let busy = m.restoring.contains(r.id)
            ColumnGrid.offloaded {
                Color.clear
                HStack(spacing: 12) {
                    AppIcon(path: r.app.path, id: r.id).flightFrame("off/" + r.id, m.flights)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.app.name).font(T.f(13, .semibold)).lineLimit(1)
                        Text("\(r.app.version) · was \(Fmt.bytes(r.originalBytes))").font(T.small).foregroundStyle(T.mute).monospacedDigit()
                    }
                }
                StorageTag(number: r.tag).frame(maxWidth: .infinity, alignment: .leading)
                Text(r.date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(T.mute).monospacedDigit()
                VStack(alignment: .leading, spacing: 1) {
                    if busy { Text("Unpacking…").font(T.small).foregroundStyle(T.mute) } else {
                        Text(r.location).foregroundStyle(T.mute)
                        if away { Text("Not connected").font(T.small).foregroundStyle(T.old) }
                    }
                }
                Text(Fmt.bytes(r.archiveBytes)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                HStack(spacing: 6) {
                    Spacer()
                    Button("Restore") { Task { await m.restore(r) } }.crateloftButton().disabled(away || busy || m.busy)
                        .help(away ? "Connect \(r.location) to restore \(r.app.name)." : "")
                    Menu {
                        Button("Show archive in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.archive)]) }.disabled(away)
                        Button("Restore to another location…") { m.restoreElsewhere(r) }.disabled(away || busy || m.busy)
                        Button("Restore and replace what's there") { Task { await m.restore(r, replacing: true) } }.disabled(away || busy || m.busy)
                        Divider()
                        Button("Delete forever…", role: .destructive) { armed = false; confirm = r.id }
                    } label: { Image(systemName: "ellipsis").frame(width: 30, height: 30) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .foregroundStyle(T.mute)
                }
            }
            .frame(height: T.rowH).padding(.horizontal, T.gutter)
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        }
    }
}

extension HistoryEntry {
    /// The app's icon from wherever it is now: installed, in the Trash, or saved by Crateloft.
    func iconPath(_ a: AppInfo) -> String {
        if FileManager.default.fileExists(atPath: a.path) { return a.path }
        return moves(for: a.bundleID).first { $0.from == a.path && $0.inTrash }?.to ?? a.path
    }

    var title: String {
        let verb = kind == .offload ? "Offloaded" : "Uninstalled"
        return apps.count == 1 ? "\(verb) \(apps[0].name)" : "\(verb) \(apps.count) apps"
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        let list = m.library.history
        VStack(spacing: 0) {
            PageHeader(title: "History", sub: "Open an entry to put back or restore single apps.")
            if let n = m.notice { NoticeBar(text: n) { m.notice = nil }.padding(.horizontal, T.gutter).padding(.bottom, 12) }
            Rectangle().fill(T.line).frame(height: 1)
            if list.isEmpty {
                EmptyState(title: "Nothing here yet", text: "Each uninstall and offload is listed here. Uninstalls can be put back while their files are still in the Trash.")
            } else {
                ScrollView { LazyVStack(spacing: 0) { ForEach(list) { h in HistoryRow(entry: h) } } }
            }
        }
        .animation(T.out, value: m.notice)
    }
}

struct HistoryRow: View {
    @Environment(AppModel.self) private var m
    var entry: HistoryEntry
    @State private var hover = false

    var body: some View {
        let h = entry
        ColumnGrid.apps {
            Color.clear
            HStack(spacing: 12) {
                HStack(spacing: -8) { ForEach(h.apps.prefix(3), id: \.bundleID) { AppIcon(path: h.iconPath($0), id: $0.bundleID, size: 24) } }
                VStack(alignment: .leading, spacing: 1) {
                    Text(h.title).font(T.f(13, .semibold)).lineLimit(1)
                    if h.apps.count > 1 {
                        Text(h.apps.map(\.name).joined(separator: ", ")).font(T.small).foregroundStyle(T.mute).lineLimit(1)
                    }
                }
            }
            Text(h.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(T.mute)
            Text(state).foregroundStyle(T.mute)
            Color.clear
            HStack(spacing: 10) {
                Spacer()
                Text(Fmt.bytes(h.bytes)).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(T.mute)
            }
        }
        .frame(height: T.rowH).padding(.horizontal, T.gutter)
        .background(hover ? T.sel.opacity(0.55) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { m.go(.entry(h.id)) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    var state: String {
        let h = entry
        let back = h.apps.filter { h.isReturned($0.bundleID) }.count
        if h.kind == .offload {
            let still = h.apps.filter { a in m.library.offloaded.contains { $0.id == a.bundleID } && !h.isReturned(a.bundleID) }.count
            if back == h.apps.count { return "Restored" }
            if back > 0 { return "\(back) of \(h.apps.count) restored" }
            return still > 0 ? "Offloaded" : "Archive deleted"
        }
        if back == h.apps.count { return "Put back" }
        let trash = h.apps.filter { h.inTrash($0.bundleID) }.count
        if back > 0 { return "\(back) of \(h.apps.count) put back" }
        return trash > 0 ? "In the Trash" : "Trash emptied"
    }
}

struct HistoryDetail: View {
    @Environment(AppModel.self) private var m
    var id: UUID
    @State private var working = false

    var body: some View {
        if let h = m.library.history.first(where: { $0.id == id }) {
            let ready = h.apps.filter { canReturn(h, $0) }
            let picked = m.historyPick.intersection(ready.map(\.bundleID))
            let verb = h.kind == .offload ? "Restore" : "Put back"
            VStack(spacing: 0) {
                PageHeader(title: h.title, sub: "\(h.date.formatted(date: .long, time: .shortened)) · \(Fmt.bytes(h.bytes)) · \(h.fileCount) items",
                           back: { m.go(.history) }) {
                    if ready.count > 1 {
                        let all = picked.count == ready.count
                        Button(all ? "Clear selection" : "Select all") {
                            withAnimation(.easeOut(duration: 0.14)) {
                                if all { m.historyPick.subtract(ready.map(\.bundleID)) } else { m.historyPick.formUnion(ready.map(\.bundleID)) }
                            }
                        }
                        .crateloftButton(.quiet)
                    }
                }
                if let n = m.notice { NoticeBar(text: n) { m.notice = nil }.padding(.horizontal, T.gutter).padding(.bottom, 12) }
                Rectangle().fill(T.line).frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(h.apps, id: \.bundleID) { a in
                            EntryRow(entry: h, app: a, ok: canReturn(h, a), status: status(h, a, m.library.offloaded.first { $0.id == a.bundleID }),
                                     working: working) { bring(h, [a.bundleID]) }
                        }
                    }
                }
                if !picked.isEmpty || working {
                    HStack(spacing: 10) {
                        Text("\(picked.count) app\(picked.count == 1 ? "" : "s") picked").font(T.f(15, .semibold)).monospacedDigit()
                        Text(h.kind == .offload ? "· unpacked from their archives" : "· back from the Trash").font(T.f(15)).foregroundStyle(T.mute)
                        Spacer()
                        Button("Clear") { withAnimation(.easeOut(duration: 0.14)) { m.historyPick.removeAll() } }.crateloftButton(.quiet)
                        Button(working ? "Working…" : "\(verb) \(picked.count) app\(picked.count == 1 ? "" : "s")") { bring(h, picked) }
                            .crateloftButton(.primary).keyboardShortcut(.defaultAction).disabled(working || m.busy)
                    }
                    .padding(.vertical, 14).padding(.horizontal, T.gutter)
                    .frame(minHeight: 60)
                    .background(T.surface)
                    .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
                    .transition(.move(edge: .bottom))
                }
            }
            .animation(T.out, value: picked.isEmpty)
            .animation(T.out, value: m.notice)
        } else {
            EmptyState(title: "This entry is gone", text: "Go back to History to see the rest.")
        }
    }

    func canReturn(_ h: HistoryEntry, _ a: AppInfo) -> Bool {
        if h.isReturned(a.bundleID) { return false }
        if h.kind == .offload { return m.library.offloaded.first { $0.id == a.bundleID }?.reachable ?? false }
        return h.inTrash(a.bundleID)
    }

    func bring(_ h: HistoryEntry, _ ids: Set<String>) {
        working = true
        Task {
            await m.giveBack(entry: h.id, ids: ids, from: .history)
            working = false
        }
    }

    func status(_ h: HistoryEntry, _ a: AppInfo, _ rec: OffloadRecord?) -> (String, Bool) {
        if h.kind == .offload {
            if h.isReturned(a.bundleID) { return ("Restored", false) }
            guard let rec else { return ("Archive deleted", true) }
            return rec.reachable ? ("Offloaded on \(rec.location)", false) : ("\(rec.location) not connected", true)
        }
        if h.isReturned(a.bundleID) { return ("Put back", false) }
        return h.inTrash(a.bundleID) ? ("In the Trash", false) : ("Trash emptied", true)
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var m
    var entry: HistoryEntry
    var app: AppInfo
    var ok: Bool
    var status: (String, Bool)
    var working: Bool
    var bring: () -> Void
    @State private var hover = false

    var body: some View {
        let h = entry, a = app
        let on = m.historyPick.contains(a.bundleID) && ok
        let rec = m.library.offloaded.first { $0.id == a.bundleID }
        let items = h.moves(for: a.bundleID).count
        ColumnGrid.apps {
            Checkbox(on: on, locked: !ok).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                AppIcon(path: h.iconPath(a), id: a.bundleID, dim: !ok).flightFrame("hist/" + a.bundleID, m.flights)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(T.f(13, .semibold)).lineLimit(1)
                    Text(a.version).font(T.small).foregroundStyle(T.mute).lineLimit(1)
                }
            }
            .foregroundStyle(ok ? T.ink : T.mute)
            Text(a.source.rawValue).foregroundStyle(T.mute)
            Text(status.0).font(T.small).foregroundStyle(status.1 ? T.old : T.mute)
            Group {
                if let rec, h.kind == .offload, !h.isReturned(a.bundleID) { StorageTag(number: rec.tag) }
                else if h.kind == .uninstall { Text("\(items) item\(items == 1 ? "" : "s")").font(T.small).foregroundStyle(T.mute).monospacedDigit() }
                else { Color.clear }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Spacer()
                if ok && (hover || working) {
                    Button(h.kind == .offload ? "Restore" : "Put back", action: bring).crateloftButton().disabled(working || m.busy)
                        .transition(.opacity)
                }
            }
        }
        .frame(height: T.rowH).padding(.horizontal, T.gutter)
        .background(on ? T.sel : hover && ok ? T.sel.opacity(0.55) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .onTapGesture {
            guard ok else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                if on { m.historyPick.remove(a.bundleID) } else { m.historyPick.insert(a.bundleID) }
            }
        }
        .help(ok ? "" : status.0)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: h.kind == .offload ? "Restore" : "Put back") { if ok { bring() } }
    }
}
