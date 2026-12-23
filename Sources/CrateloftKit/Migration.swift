import Foundation

/// Moves what the app kept while it was called Tuck: its settings, its library folder and the
/// archive paths recorded in it. Runs once, before anything reads them. Never deletes the old copies
/// of settings; the folder itself is moved, so archives aren't duplicated.
public enum Migration {
    public static let legacyDomain = "io.github.wingedpanther.tuck"
    static let keys = ["onboarded", "skippedAccess", "archiveFolder", "keepArchives", "packCaches", "recentFolders", "flightsAlways"]

    public static func run(home: String = NSHomeDirectory(), defaults: UserDefaults = .standard) {
        let support = home + "/Library/Application Support"
        let oldFolder = support + "/Tuck", newFolder = support + "/Crateloft"
        guard !defaults.bool(forKey: "migratedFromTuck") else { return }

        // Settings: copy any the new app doesn't have yet.
        for k in keys where defaults.object(forKey: k) == nil {
            if let v = CFPreferencesCopyAppValue(k as CFString, legacyDomain as CFString) { defaults.set(v, forKey: k) }
        }
        moveFolder(from: oldFolder, to: newFolder)
        // Paths that pointed into the old folder now point into the new one.
        if let f = defaults.string(forKey: "archiveFolder") { defaults.set(rebase(f, oldFolder, newFolder), forKey: "archiveFolder") }
        if let r = defaults.stringArray(forKey: "recentFolders") { defaults.set(r.map { rebase($0, oldFolder, newFolder) }, forKey: "recentFolders") }
        defaults.set(true, forKey: "migratedFromTuck")
    }

    /// Moves the library folder if only the old one exists, then fixes the archive paths it records.
    public static func moveFolder(from old: String, to new: String) {
        let fm = FileManager.default
        // Never merge into or replace a folder the new app already made.
        guard fm.fileExists(atPath: old), !fm.fileExists(atPath: new) else { return }
        guard (try? fm.moveItem(atPath: old, toPath: new)) != nil else { return }
        let file = new + "/library.json"
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let data = fm.contents(atPath: file), var lib = try? d.decode(Library.self, from: data) else { return }
        for i in lib.offloaded.indices { lib.offloaded[i].archive = rebase(lib.offloaded[i].archive, old, new) }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        try? e.encode(lib).write(to: URL(fileURLWithPath: file), options: .atomic)
    }

    static func rebase(_ p: String, _ old: String, _ new: String) -> String {
        p == old || p.hasPrefix(old + "/") ? new + p.dropFirst(old.count) : p
    }
}
