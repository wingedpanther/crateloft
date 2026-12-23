import Foundation

public enum Permissions {
    /// Reads a file only Full Disk Access can open. macOS answers with EPERM instead of a prompt.
    public static var fullDiskAccess: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in [home + "/Library/Application Support/com.apple.TCC/TCC.db", "/Library/Application Support/com.apple.TCC/TCC.db"] {
            let fd = open(p, O_RDONLY)
            if fd >= 0 { close(fd); return true }
        }
        return false
    }

    public static func openSettings(_ pane: String) {
        Sys.run("/usr/bin/open", ["x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)"])
    }
}
