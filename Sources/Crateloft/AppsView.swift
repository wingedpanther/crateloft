import SwiftUI
import CrateloftKit

struct AppsView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        @Bindable var m = m
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Apps").font(T.f(24, .semibold)).kerning(-0.24)
                        Text(m.scanning ? "Looking through Applications…" : "\(m.apps.count) apps · \(Fmt.bytes(m.apps.reduce(0) { $0 + m.bytes($1) })) with their data")
                            .font(T.small).foregroundStyle(T.mute).monospacedDigit()
                    }
                    Spacer()
                    SearchField(text: $m.query).frame(width: 240)
                }
                .padding(.top, 20)
                if let n = m.notice { NoticeBar(text: n) { m.notice = nil } }
                if !m.fullDiskAccess && !m.scanning { AccessBar() }
                if !m.unusedApps.isEmpty && !m.busy { Banner() }
                HStack(spacing: 8) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        let c = m.count(f)
                        if c != 0 { Chip(title: f.rawValue, count: c, on: m.filter == f) { withAnimation(T.out) { m.filter = f } } }
                    }
                }
            }
            .padding(.horizontal, T.gutter)
            .padding(.bottom, 12)

            header
            Divider().overlay(T.line)
            if m.scanning {
                VStack { ProgressView().controlSize(.small); Text("Reading app bundles").font(T.small).foregroundStyle(T.mute) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if m.visible.isEmpty {
                VStack(spacing: 6) {
                    Text(m.query.isEmpty ? "No apps here" : "No apps match \"\(m.query)\"").font(T.f(15, .semibold))
                    Text(m.query.isEmpty ? "Try another filter." : "Search looks at app names. Clear the search to see all \(m.apps.count) apps.")
                        .foregroundStyle(T.mute)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(m.visible) { a in AppRow(app: a) }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { m.flights.list = $0 }
            }
            if !m.selected.isEmpty || m.busy { BottomBar().transition(.move(edge: .bottom)) }
        }
        .animation(T.out, value: m.selected.isEmpty)
        .animation(T.out, value: m.notice)
    }

    var header: some View {
        ColumnGrid.apps.callAsFunction {
            Color.clear
            sortButton("App", .name)
            sortButton("Came from", .source)
            sortButton("Last opened", .lastOpened)
            Color.clear
            sortButton("Size", .size).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 34)
        .padding(.horizontal, T.gutter)
    }

    func sortButton(_ t: String, _ k: SortKey) -> some View {
        let on = (m.filter == .largest && k == .size) || (m.filter != .largest && m.sort.key == k)
        return Button { withAnimation(T.out) { m.setSort(k) } } label: {
            HStack(spacing: 3) {
                Text(t)
                if on { Image(systemName: (m.filter == .largest ? false : m.sort.ascending) ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .font(T.label).foregroundStyle(on ? T.ink : T.mute)
        }
        .buttonStyle(.plain)
    }
}

struct AppRow: View {
    @Environment(AppModel.self) private var m
    var app: AppInfo
    @State private var hover = false

    var body: some View {
        let on = m.selection.contains(app.bundleID)
        ColumnGrid.apps.callAsFunction {
            Checkbox(on: on, locked: app.locked).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                AppIcon(path: app.path, dim: app.locked)
                    .opacity(m.flights.flown.contains(app.bundleID) || m.flights.arriving.contains(app.bundleID) ? 0 : 1)
                    .flightFrame("apps/" + app.bundleID, m.flights)
                    .scaleEffect(on ? 1.04 : 1)
                    .offset(y: on ? -1 : 0)
                    .shadow(color: Color(red: 31 / 255, green: 42 / 255, blue: 48 / 255).opacity(on ? 0.22 : 0.0), radius: on ? 5 : 0, y: on ? 4 : 0)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(T.f(13, .semibold)).lineLimit(1)
                    Text(app.version).font(T.small).foregroundStyle(T.mute).lineLimit(1)
                }
            }
            .foregroundStyle(app.locked ? T.mute : T.ink)
            Text(app.source.rawValue).foregroundStyle(T.mute)
            Text(Sys.isRunning(app.bundleID) ? "Open now" : Fmt.lastOpened(app)).foregroundStyle(m.unused(app) ? T.old : T.mute).monospacedDigit()
            statusCell
            Text(Fmt.bytes(m.bytes(app))).monospacedDigit().foregroundStyle(app.locked ? T.mute : T.ink).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: T.rowH)
        .padding(.horizontal, T.gutter)
        .background(on ? T.sel : hover && !app.locked ? T.sel.opacity(0.55) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { withAnimation(.easeOut(duration: 0.14)) { m.toggle(app) } }
        .help(app.locked ? "Part of macOS. Crateloft leaves it alone." : "")
    }

    @ViewBuilder var statusCell: some View {
        switch m.status[app.bundleID] {
        case .working(let label, let v)?:
            VStack(alignment: .leading, spacing: 4) { Text(label).font(T.small).foregroundStyle(T.mute).monospacedDigit(); ProgressLine(value: v) }
        case .done(let label)?:
            Label(label, systemImage: "checkmark").font(T.small).foregroundStyle(T.green)
        case .skipped(let why)?:
            Text(why).font(T.small).foregroundStyle(T.old).lineLimit(2)
        case .waiting?:
            Text("Waiting").font(T.small).foregroundStyle(T.mute)
        case nil:
            if let b = m.badge(app) { Badge(text: b) } else { Color.clear }
        }
    }
}

struct Banner: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        let unused = m.unusedApps
        let all = unused.allSatisfy { m.selection.contains($0.bundleID) }
        HStack(spacing: 12) {
            Image(systemName: "tag").font(.system(size: 18)).foregroundStyle(T.tagInk)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(unused.count) app\(unused.count == 1 ? " hasn't" : "s haven't") been opened in 90 days").font(T.f(14.5, .semibold))
                Text("\(unused.count == 1 ? "It takes" : "Together they take") \(Fmt.bytes(unused.reduce(0) { $0 + m.bytes($1) })), data included.").font(T.small).monospacedDigit()
            }
            Spacer()
            Button(all ? "Clear selection" : "Select them") {
                if all { withAnimation(.easeOut(duration: 0.14)) { m.selection.subtract(unused.map(\.bundleID)) } } else { m.selectInTurn(unused) }
            }
            .crateloftButton(.onTag)
        }
        .foregroundStyle(T.tagInk)
        .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 16)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.tag))
    }
}

struct AccessBar: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock").foregroundStyle(T.mute)
            Text("Full Disk Access is off, so sizes leave out sandboxed apps' data and Crateloft leaves those folders in place.")
                .foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open System Settings") { Permissions.openSettings("Privacy_AllFiles") }.crateloftButton(.quiet)
        }
        .padding(.vertical, 6).padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(T.line))
    }
}

struct NoticeBar: View {
    var text: String
    var close: () -> Void
    var body: some View {
        HStack {
            Text(text)
            Spacer()
            Button("OK", action: close).crateloftButton(.quiet)
        }
        .padding(.vertical, 8).padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(T.line))
    }
}

struct SearchField: View {
    @Binding var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(T.mute).font(.system(size: 12))
            TextField("Search apps", text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(T.mute) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(T.surface))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(T.line))
    }
}

struct BottomBar: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        HStack(spacing: 10) {
            if let ask = m.quitAsk {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(T.old).font(.system(size: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ask.name) didn't quit").font(T.f(15, .semibold))
                    Text("It may be waiting on a dialog or have unsaved work. Force quitting loses anything unsaved.").font(T.small).foregroundStyle(T.mute)
                }
                Spacer()
                Button("Skip \(ask.name)") { m.answerQuit(false) }.crateloftButton().keyboardShortcut(.cancelAction)
                Button("Force quit") { m.answerQuit(true) }.crateloftButton()
            } else if m.busy {
                VStack(alignment: .leading, spacing: 6) {
                    Text(m.batchTitle).font(T.f(15, .semibold)).monospacedDigit()
                    ProgressLine(value: m.batchProgress).frame(width: 320)
                }
                Spacer()
                Button(m.stopRequested ? "Stopping after this app" : "Stop after this app") { m.stopRequested = true }
                    .crateloftButton().disabled(m.stopRequested)
            } else {
                let sel = m.selected
                HStack(spacing: 4) {
                    Text("\(sel.count) app\(sel.count == 1 ? "" : "s")").font(T.f(15, .semibold))
                    Text("· \(Fmt.bytes(sel.reduce(0) { $0 + m.bytes($1) })), data included").font(T.f(15)).foregroundStyle(T.mute)
                }
                .monospacedDigit()
                Spacer()
                Button("Clear") { withAnimation(.easeOut(duration: 0.14)) { m.selection.removeAll() } }.crateloftButton(.quiet)
                Button("Uninstall…") { m.openSheet(.uninstall) }.crateloftButton()
                Button("Offload…") { m.openSheet(.offload) }.crateloftButton(.primary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.vertical, 14).padding(.horizontal, T.gutter)
        .frame(minHeight: 60)
        .background(m.quitAsk != nil ? T.tag.opacity(0.35) : T.surface)
        .animation(T.out, value: m.quitAsk != nil)
        .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
    }
}
