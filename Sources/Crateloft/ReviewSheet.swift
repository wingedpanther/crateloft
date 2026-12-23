import SwiftUI
import CrateloftKit

struct ReviewSheet: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        let mode = m.sheetMode ?? .offload
        let sel = m.selected
        let ok = sel.filter { m.eligible($0, mode) }.count
        let s = ok == 1 ? "" : "s"
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(mode == .offload ? "Offload \(ok) app\(s)" : "Uninstall \(ok) app\(s)").font(T.f(19, .semibold))
                Text(mode == .offload
                     ? "Each app and its data are packed into an encrypted archive \(m.destination == "This Mac" ? "on this Mac" : "on \(m.destination)"), then removed from this Mac. Restore puts every file back where it was."
                     : "The apps and the files they keep go to the Trash. You can put them back from History while they are still there.")
                    .foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26).padding(.top, 22).padding(.bottom, 16)
            Rectangle().fill(T.line).frame(height: 1)
            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 2) { ForEach(sel) { a in appItem(a, mode) } }.padding(10)
                }
                .frame(width: 250)
                Rectangle().fill(T.line).frame(width: 1)
                if let id = m.focus, let a = sel.first(where: { $0.bundleID == id }) { FileList(app: a, mode: mode) } else { Spacer() }
            }
            footer(mode: mode, ok: ok)
        }
        .frame(width: 820, height: 600)
        .background(T.ground)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
        .shadow(color: Color(red: 31 / 255, green: 42 / 255, blue: 48 / 255).opacity(0.34), radius: 25, y: 18)
        .onExitCommand { m.closeSheet() }
    }

    func appItem(_ a: AppInfo, _ mode: Mode) -> some View {
        let focused = m.focus == a.bundleID
        let dim = m.focus != nil && !focused
        return Button { withAnimation(.easeOut(duration: 0.16)) { m.focus = a.bundleID } } label: {
            HStack(spacing: 10) {
                AppIcon(path: a.path, size: 28).opacity(dim ? 0.5 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(T.f(13, .semibold)).foregroundStyle(dim ? T.mute : T.ink).lineLimit(1)
                    if let r = m.reason(a, mode) {
                        Text(r).font(T.small).foregroundStyle(m.eligible(a, mode) || m.plans[a.bundleID] == nil ? T.mute : T.old)
                    } else {
                        Text(Fmt.bytes(m.plans[a.bundleID]?.bytes ?? 0)).font(T.small).foregroundStyle(T.mute).monospacedDigit()
                    }
                }
                Spacer()
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 7).fill(focused ? T.surface : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func footer(mode: Mode, ok: Int) -> some View {
        let t = m.sheetTotals
        let summary: String = mode == .offload
            ? "Frees \(Fmt.bytes(t.removed - t.packed)) now. Archives take about \(Fmt.bytes(t.packed))."
            : "\(Fmt.bytes(t.removed)) and \(t.files) item\(t.files == 1 ? "" : "s") go to the Trash."
        return HStack(spacing: 10) {
            Text(ok == 0 ? "Nothing here can be \(mode == .offload ? "offloaded" : "uninstalled") yet." : summary)
                .foregroundStyle(T.mute).monospacedDigit()
            Spacer()
            Button("Cancel") { m.closeSheet() }.crateloftButton().keyboardShortcut(.cancelAction)
            Button(mode == .offload ? "Offload \(ok) app\(ok == 1 ? "" : "s")" : "Move \(ok) app\(ok == 1 ? "" : "s") to the Trash") { m.run() }
                .crateloftButton(.primary).keyboardShortcut(.defaultAction).disabled(ok == 0)
        }
        .padding(.horizontal, 26).padding(.vertical, 14)
        .background(T.surface)
        .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
    }
}

struct FileList: View {
    @Environment(AppModel.self) private var m
    var app: AppInfo
    var mode: Mode

    static let names: [FileKind: String] = [.app: "The app", .data: "Data", .settings: "Settings", .caches: "Caches and logs", .background: "Background items"]

    var body: some View {
        @Bindable var m = m
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(m.notes(app, mode).enumerated()), id: \.offset) { _, n in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: n.stop ? "nosign" : "exclamationmark.triangle").foregroundStyle(T.old).font(.system(size: 14))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.title).font(T.f(13, .semibold))
                            Text(n.text).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(T.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(T.line))
                }
                if m.plans[app.bundleID] == nil {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Measuring \(app.name)'s files…").foregroundStyle(T.mute) }
                }
                if let plan = m.plans[app.bundleID] {
                    let all = plan.items.filter { $0.bytes >= 0 }.map(\.path)
                    let ticked = all.filter { plan.included.contains($0) }.count
                    HStack {
                        Text("\(ticked) of \(all.count) ticked").font(T.small).foregroundStyle(T.mute).monospacedDigit()
                        Spacer()
                        if ticked < all.count {
                            Button("Select all") { withAnimation(.easeOut(duration: 0.14)) { m.plans[app.bundleID]?.included.formUnion(all) } }
                                .crateloftButton(.quiet)
                        }
                        if plan.included != m.makePlan(app, plan.items, mode).included {
                            Button("Only its own files") {
                                withAnimation(.easeOut(duration: 0.14)) { m.plans[app.bundleID]?.included = m.makePlan(app, plan.items, mode).included }
                            }
                            .crateloftButton(.quiet)
                        }
                    }
                    .padding(.bottom, -4)
                    VStack(spacing: 0) {
                        ForEach(FileKind.allCases, id: \.self) { kind in
                            let sure = plan.items.filter { $0.kind == kind && !$0.mightBelong }
                            if !sure.isEmpty { fileRow(title: Self.names[kind] ?? "", items: sure, kind: kind, plan: plan, maybe: false) }
                        }
                        ForEach(plan.items.filter(\.mightBelong)) { it in
                            fileRow(title: (it.path as NSString).lastPathComponent, items: [it], kind: it.kind, plan: plan, maybe: true)
                        }
                    }
                }
                Toggle("Show file locations", isOn: $m.showPaths).toggleStyle(.switch).controlSize(.mini).foregroundStyle(T.mute)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
        }
    }

    func fileRow(title: String, items: [FoundItem], kind: FileKind, plan: Plan, maybe: Bool) -> some View {
        let paths = items.map(\.path)
        let live = items.filter { $0.bytes >= 0 }.map(\.path)
        let on = !live.isEmpty && live.allSatisfy { plan.included.contains($0) }
        let unseen = items.allSatisfy { $0.bytes < 0 }
        let fixed = kind == .app || unseen
        let bytes = items.reduce(Int64(0)) { $0 + max($1.bytes, 0) }
        let unknown = items.contains { $0.bytes < 0 }
        return HStack(alignment: .top, spacing: 10) {
            Checkbox(on: on, locked: fixed)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(T.f(13, .semibold))
                    if maybe { Badge(text: "Might belong to this app") }
                    if items.contains(where: \.needsAdmin) { Badge(text: "Needs admin") }
                }
                if items.count > 1 { Text("In \(items.count) places").font(T.small).foregroundStyle(T.mute) }
                if maybe, let names = items.first?.sharedWith, !names.isEmpty {
                    Text("Also used by \(names.count <= 2 ? names.joined(separator: " and ") : "\(names[0]), \(names[1]) and \(names.count - 2) more")").font(T.small).foregroundStyle(T.old)
                }
                if maybe, let p = paths.first {
                    let parent = ((p as NSString).deletingLastPathComponent as NSString).lastPathComponent
                    Text("In \(p.hasPrefix(NSHomeDirectory()) ? "your" : "the system") \(parent) folder").font(T.small).foregroundStyle(T.mute)
                }
                if unseen { Text("Needs Full Disk Access to look inside, so it stays put.").font(T.small).foregroundStyle(T.old) }
                if kind == .caches && mode == .offload && !on {
                    Text("Left out. The app rebuilds these, so they get deleted, not packed.").font(T.small).foregroundStyle(T.mute)
                }
                if m.showPaths {
                    ForEach(paths, id: \.self) { p in
                        Text(p.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(T.mute).textSelection(.enabled).lineLimit(2)
                    }
                }
            }
            Spacer()
            Text(unknown && bytes == 0 ? "Not measured" : Fmt.bytes(bytes)).monospacedDigit().foregroundStyle(on && !unknown ? T.ink : T.mute)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !fixed else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                if on { m.plans[app.bundleID]?.included.subtract(live) } else { m.plans[app.bundleID]?.included.formUnion(live) }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
    }
}
