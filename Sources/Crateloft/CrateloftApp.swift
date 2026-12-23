import SwiftUI
import AppKit
import CrateloftKit

@main
struct CrateloftApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @State private var model: AppModel

    init() {
        // Screenshot runs use a scratch copy; they must not move the real library.
        if ProcessInfo.processInfo.environment["CRATELOFT_SNAPSHOT"] == nil { Migration.run() }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        Window("Crateloft", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1100, minHeight: 680)
                .task { Snapshot.scheduleIfAsked(model); await model.scan() }
        }
        .defaultSize(width: 1320, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Apps") {
                Button("Rescan") { Task { await model.scan() } }.keyboardShortcut("r")
            }
            CommandGroup(replacing: .help) {
                Button("Crateloft source code") { NSWorkspace.shared.open(Links.source) }
                CoffeeButton { Text("Buy me a coffee…") }
            }
        }
        Settings {
            SettingsView().environment(model)
        }
        Window("Buy me a coffee", id: Coffee.windowID) {
            CoffeeView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

struct RootView: View {
    @Environment(AppModel.self) private var m
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: T.sidebarW)
            ZStack(alignment: .top) {
                T.ground
                Group {
                    if m.showOnboarding { Onboarding() } else {
                        switch m.screen {
                        case .apps: AppsView()
                        case .offloaded: OffloadedView()
                        case .history: HistoryView()
                        case .entry(let id): HistoryDetail(id: id)
                        case .done: DoneView()
                        }
                    }
                }
                .id(m.showOnboarding ? "onboarding" : "\(m.screen)")
                .transition(T.sceneTransition(reduce))
                if m.sheetMode != nil {
                    T.scrim
                        .onTapGesture { m.closeSheet() }
                        .transition(.opacity.animation(reduce ? .easeOut(duration: 0.18) : .timingCurve(0.33, 1, 0.68, 1, duration: 0.3)))
                    ReviewSheet()
                        .transition(reduce ? .opacity : .move(edge: .top))
                        .zIndex(2)
                }
                if let t = m.toast {
                    VStack {
                        Spacer()
                        ToastView(toast: t)
                            .id(t.id)
                            .padding(.bottom, (m.screen == .apps && (!m.selected.isEmpty || m.busy)) || m.historyPick.count > 0 ? 78 : 22)
                            .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: 10)))
                    }
                    .allowsHitTesting(false)
                    .zIndex(3)
                }
            }
            .clipped()
        }
        .overlay { FlightLayer() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.refreshTrash(); m.refreshAccess(); m.refreshHelper() }
        .coordinateSpace(.named("root"))
        .ignoresSafeArea()
        .foregroundStyle(T.ink)
        .font(T.body)
        .tint(T.green)
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 40)
            Group {
                nav(.apps, "Apps", "square.grid.2x2", count: m.apps.count)
                nav(.offloaded, "Offloaded", "archivebox", count: m.library.offloaded.count, tag: true)
                nav(.history, "History", "clock.arrow.circlepath", count: nil)
            }
            .opacity(m.showOnboarding ? 0.4 : 1)
            Spacer()
            Text("This Mac").font(T.label).foregroundStyle(T.sideMute).padding(.leading, 8).padding(.bottom, 4)
            storage
            Text("Offload to").font(T.label).foregroundStyle(T.sideMute).padding(.leading, 8).padding(.top, 14).padding(.bottom, 4)
            destination
            coffee
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
        .frame(maxHeight: .infinity)
        .background(T.slate)
    }

    var coffee: some View {
        CoffeeButton {
            Label("Buy me a coffee", systemImage: "cup.and.saucer")
                .font(T.small).foregroundStyle(T.sideMute)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
        .help("Crateloft is free. A coffee helps keep it going.")
    }

    var destination: some View {
        let here = m.library.offloaded.filter { $0.archive.hasPrefix(m.archiveFolder + "/") }
        return Menu {
            Button { m.useFolder(Library.archives) } label: {
                Label("This Mac", systemImage: m.archiveFolder == Library.archives ? "checkmark" : "laptopcomputer")
            }
            ForEach(m.recentFolders, id: \.self) { f in
                Button { m.useFolder(f) } label: {
                    Label("\(Destination.name(of: f)) · \((f as NSString).lastPathComponent)", systemImage: m.archiveFolder == f ? "checkmark" : "externaldrive")
                }
            }
            Divider()
            Button("Choose a folder…") { m.chooseFolder() }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.destination).font(T.f(13, .semibold)).foregroundStyle(T.sideInk)
                    if m.destinationMissing {
                        Text("Not connected").font(T.small).foregroundStyle(T.tagMark)
                    } else {
                        Text(here.isEmpty ? "No archives yet" : "\(here.count) archive\(here.count == 1 ? "" : "s") · \(Fmt.bytes(here.reduce(0) { $0 + $1.archiveBytes }))")
                            .font(T.small).foregroundStyle(T.sideMute).monospacedDigit()
                    }
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(T.sideMute)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.slate2))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .disabled(m.busy)
        .help("Where offloaded apps are kept")
    }

    var storage: some View {
        let (free, total) = m.free
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                TickText(value: Fmt.bytes(free)).font(T.f(15, .semibold)).foregroundStyle(T.sideInk)
                Text("free of \(Fmt.bytes(total).replacingOccurrences(of: ".0", with: ""))").font(T.small).foregroundStyle(T.sideMute)
            }
            .monospacedDigit()
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(T.tagMark).frame(width: g.size.width * CGFloat(total > 0 ? 1 - Double(free) / Double(total) : 0))
                }
            }
            .frame(height: 6)
            .animation(T.move, value: free)
            if m.trashBytes > 0 {
                Text("\(Fmt.bytes(m.trashBytes)) from uninstalls is still in the Trash. Empty it to free the space.")
                    .font(T.small).foregroundStyle(T.sideMute).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.slate2))
    }

    func nav(_ s: Screen, _ title: String, _ icon: String, count: Int?, tag: Bool = false) -> some View {
        let on = m.screen == s || (s == .apps && m.screen == .done) || (s == .history && { if case .entry = m.screen { return true }; return false }())
        return Button { m.go(s) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14)).frame(width: 18)
                    .bump(m.flights.bumps[s] ?? 0)
                    .navFrame(s, m.flights)
                Text(title).font(T.f(13, .medium))
                Spacer()
                if let count, count > 0 {
                    if tag {
                        TickText(value: "\(count)").font(T.f(11, .semibold)).foregroundStyle(T.tagMarkInk)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(T.tagMark))
                    } else {
                        TickText(value: "\(count)").font(T.small).foregroundStyle(T.sideMute)
                    }
                }
            }
            .monospacedDigit()
            .foregroundStyle(T.sideInk)
            .padding(.horizontal, 8).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? T.ground.opacity(0.15) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        @Bindable var m = m
        VStack(alignment: .leading, spacing: 0) {
            section("Offload to") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.destination).font(T.f(13, .semibold))
                        Text(m.archiveFolder.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(T.small).foregroundStyle(T.mute)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if m.archiveFolder != Library.archives { Button("Use this Mac") { m.useFolder(Library.archives) }.crateloftButton(.quiet) }
                    Button("Choose…") { m.chooseFolder() }.crateloftButton()
                }
                Text("A folder on an external drive frees the whole size of each app. On this Mac, offload saves what compression saves.")
                    .font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            section("Offload") {
                Toggle("Pack caches too", isOn: $m.packCaches).toggleStyle(.checkbox)
                Text("Apps rebuild their caches, so Crateloft deletes them by default. Packing them makes archives larger.")
                    .font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            section("Restore") {
                Toggle("Keep the archive after restoring", isOn: $m.keepArchives).toggleStyle(.checkbox)
                Text("Off: the archive is deleted once the app is back. On: it stays in the folder, and you can delete it in Finder.")
                    .font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            section("Motion") {
                Toggle("Show icon flights even with Reduce Motion on", isOn: $m.flightsAlways).toggleStyle(.checkbox)
                Text("macOS has Reduce Motion on, so Crateloft fades icons in place. Turn this on to watch them fly to Offloaded and the Trash.")
                    .font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            section("Admin access") {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(helperTitle).font(T.f(13, .semibold))
                        Text(helperDetail).font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    switch m.helper {
                    case .off: Button("Set up helper") { m.turnHelperOn() }.crateloftButton()
                    case .waitingForApproval: Button("Open Login Items") { HelperService.openLoginItems() }.crateloftButton()
                    case .on: Button("Turn off") { m.turnHelperOff() }.crateloftButton(.quiet)
                    case .missing: EmptyView()
                    }
                }
            }
            section("Passwords") {
                Text("Sign-ins an app saved in your Keychain stay there while it's offloaded, so they still show in the Passwords app.")
                    .font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            section("About") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Crateloft \(Links.version)").font(T.f(13, .semibold))
                    Text("Free and open source under the GNU GPL v3. If it saved you some space, a coffee keeps it going.")
                        .font(T.small).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    CoffeeButton { Text("Buy me a coffee") }.crateloftButton()
                    Button("Source code") { NSWorkspace.shared.open(Links.source) }.crateloftButton(.quiet)
                }.padding(.top, 4)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear { m.refreshHelper() }
        .background(T.ground)
        .foregroundStyle(T.ink)
        .tint(T.green)
    }

    var helperTitle: String {
        switch m.helper {
        case .off: return "Crateloft asks for your password"
        case .waitingForApproval: return "Waiting for your approval"
        case .on: return "Helper is on"
        case .missing: return "Helper is missing"
        }
    }

    var helperDetail: String {
        switch m.helper {
        case .off: return "Apps installed for all users belong to the system, so moving them needs an administrator. Set up Crateloft's helper once and it won't ask again."
        case .waitingForApproval: return "Turn on Crateloft in System Settings › General › Login Items, under Allow in the Background."
        case .on: return "Crateloft moves system-owned app files without asking for your password. The helper only touches apps and the files they leave around."
        case .missing: return "This copy of Crateloft was built without a signed helper, so it asks for your password."
        }
    }

    func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(T.label).foregroundStyle(T.mute)
            content()
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
    }
}
