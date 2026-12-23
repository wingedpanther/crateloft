import Foundation
import Security
import CoreServices

public enum AppScanner {
    public static var defaultDirs: [String] { ["/Applications", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications"] }

    public static func scan(dirs: [String] = defaultDirs) -> [AppInfo] {
        let casks = caskTokens()
        return dirs.flatMap { d in
            ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".app") }
                .compactMap { try? inspect(URL(fileURLWithPath: d + "/" + $0), casks: casks) }
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func inspect(_ url: URL, casks: Set<String> = []) throws -> AppInfo {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { throw CrateloftError("Not an app: \(url.lastPathComponent)") }
        let fm = FileManager.default
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
        let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let list = { (sub: String) in ((try? fm.contentsOfDirectory(atPath: url.appendingPathComponent(sub).path)) ?? []).sorted() }
        let netext = list("Contents/PlugIns").filter { appex in
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/PlugIns/\(appex)/Contents/Info.plist"))
            let point = (info?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String ?? ""
            return point.hasPrefix("com.apple.networkextension")
        }
        var st = stat()
        lstat(url.path, &st)
        let restricted = (st.st_flags & UInt32(SF_RESTRICTED)) != 0
        let appStore = fm.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt").path)
        let fileName = url.deletingPathExtension().lastPathComponent
        let source: AppSource = restricted ? .apple : appStore ? .appStore
            : casks.contains(normal(fileName)) || casks.contains(normal(name)) ? .homebrew : .download
        let (team, sandboxed) = signing(url)
        let md = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL)
        let spotlight = md.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
        let added = md.flatMap { MDItemCopyAttribute($0, kMDItemDateAdded) as? Date }
        let lastUsed = [spotlight, prefsWritten(id)].compactMap { $0 }.max()
        let mdSize = md.flatMap { MDItemCopyAttribute($0, "kMDItemPhysicalSize" as CFString) as? NSNumber }?.int64Value
        var info = AppInfo(path: url.path, bundleID: id, name: name, version: version, teamID: team, source: source,
                           sandboxed: sandboxed, locked: restricted, ownedByRoot: st.st_uid == 0, lastUsed: lastUsed,
                           appBytes: mdSize ?? -1, added: added, systemExtensions: list("Contents/Library/SystemExtensions"),
                           networkExtensions: netext, privilegedHelpers: list("Contents/Library/LaunchServices"))
        info.managed = managed(id) ? true : nil
        return info
    }

    /// A management profile writes the app's settings under /Library/Managed Preferences.
    static func managed(_ id: String, root: String = "/Library/Managed Preferences") -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "\(root)/\(id).plist") || fm.fileExists(atPath: "\(root)/\(NSUserName())/\(id).plist")
    }

    static func prefsWritten(_ id: String) -> Date? {
        var st = stat()
        let path = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Preferences/\(id).plist"
        guard lstat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
    }

    static func normal(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    static func caskTokens() -> Set<String> {
        let roots = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]
        return Set(roots.flatMap { ((try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? []).map(normal) })
    }

    static func signing(_ url: URL) -> (String?, Bool) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return (nil, false) }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return (nil, false) }
        let ents = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        return (dict[kSecCodeInfoTeamIdentifier as String] as? String, (ents?["com.apple.security.app-sandbox"] as? Bool) ?? false)
    }

    public static func otherCopies(of app: AppInfo) -> [String] {
        let urls = LSCopyApplicationURLsForBundleIdentifier(app.bundleID as CFString, nil)?.takeRetainedValue() as? [URL] ?? []
        return urls.map(\.path).filter { $0 != app.path && !$0.contains(".noindex/") && !$0.hasPrefix("/Volumes/") }
    }
}
