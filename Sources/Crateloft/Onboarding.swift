import SwiftUI
import CrateloftKit

struct Onboarding: View {
    @Environment(AppModel.self) private var m
    @State private var step = 0
    @State private var key: String?
    @State private var saved = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<2) { i in Capsule().fill(i == step ? T.green : T.board).frame(width: i == step ? 18 : 6, height: 6) }
            }
            .animation(T.out, value: step)
            .padding(.bottom, 22)
            if step == 0 { permissions } else { recovery }
        }
        .frame(width: 580, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.refreshAccess() }
        .task { while !Task.isCancelled && !m.fullDiskAccess { try? await Task.sleep(for: .seconds(1.5)); m.refreshAccess() } }
    }

    var permissions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Before Crateloft can tidy up").font(T.f(28, .semibold)).kerning(-0.28)
            Text("macOS asks you to allow two things. Crateloft only looks at apps and the files they leave behind. It never opens your documents.")
                .font(T.f(15)).foregroundStyle(T.mute).padding(.top, 8).padding(.bottom, 22).fixedSize(horizontal: false, vertical: true)
            row(done: m.fullDiskAccess, title: "Full Disk Access", note: "So Crateloft can find the settings and data each app keeps in your Library.", pane: "Privacy_AllFiles")
            row(done: nil, title: "App Management", note: "So Crateloft can move apps out of the Applications folder. macOS asks the first time Crateloft moves one.", pane: "Privacy_AppBundles")
            HStack {
                if !m.fullDiskAccess {
                    Text("Add Crateloft with the + button, then come back. Crateloft notices on its own.").font(T.small).foregroundStyle(T.mute)
                }
                Spacer()
                if !m.fullDiskAccess {
                    Button("Continue without it") { m.skippedAccess = true; withAnimation(T.out) { step = 1 } }.crateloftButton(.quiet)
                        .help("Crateloft still works, but can't look inside sandboxed apps' folders, so those stay where they are.")
                }
                Button("Continue") { withAnimation(T.out) { step = 1 } }.crateloftButton(.primary).disabled(!m.fullDiskAccess).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
    }

    func row(done: Bool?, title: String, note: String, pane: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done == true ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 18)).foregroundStyle(done == true ? T.green : T.mute)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(T.f(13, .semibold))
                Text(note).font(T.f(12.5)).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if done == true { Text("Allowed").font(T.small).foregroundStyle(T.green) }
            else { Button("Open System Settings") { Permissions.openSettings(pane) }.crateloftButton() }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
    }

    var recovery: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your recovery key").font(T.f(28, .semibold)).kerning(-0.28)
            Text("Offloaded apps are encrypted. If this Mac is replaced or its Keychain is reset, you'll need this key to open them. Crateloft can't show it again.")
                .font(T.f(15)).foregroundStyle(T.mute).padding(.top, 8).padding(.bottom, 22).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                Text(key ?? "Making your key…").font(.system(size: 18, weight: .semibold, design: .monospaced)).kerning(1)
                    .foregroundStyle(T.tagInk).textSelection(.enabled).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Copy") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(key ?? "", forType: .string)
                        m.say("Recovery key copied to the clipboard")
                    }
                    .crateloftButton(.onTag)
                    Button("Save as file…") { saveKey() }.crateloftButton(.onTag)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(T.tag))
            if let error { Text(error).foregroundStyle(T.old).padding(.top, 10) }
            Toggle("I've saved my recovery key somewhere safe", isOn: $saved).toggleStyle(.checkbox).padding(.top, 18)
            HStack {
                Spacer()
                Button("Start using Crateloft") {
                    UserDefaults.standard.set(true, forKey: "onboarded")
                    withAnimation(T.out) { m.onboarded = true }
                }
                .crateloftButton(.primary).disabled(!saved || key == nil).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
        .task {
            do { key = KeyStore.recoveryString(try KeyStore().key()) } catch { self.error = "\(error)" }
        }
    }

    func saveKey() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Crateloft recovery key.txt"
        guard panel.runModal() == .OK, let url = panel.url, let key else { return }
        do {
            try "Crateloft recovery key\n\n\(key)\n\nYou need this to open offloaded apps on a new Mac or after a Keychain reset.\n".write(to: url, atomically: true, encoding: .utf8)
            m.say("Saved \(url.lastPathComponent)")
        } catch {
            self.error = "Couldn't save the key there. Try another folder."
        }
    }
}
