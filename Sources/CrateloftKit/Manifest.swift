import Foundation
import CryptoKit

public struct FileRecord: Codable, Sendable, Equatable {
    public var path: String
    public var type: String
    public var mode: UInt16
    public var size: Int64
    public var mtime: Double
    public var sha256: String?
    public var link: String?
    public var xattrs: [String]
}

public struct Manifest: Codable, Sendable {
    public var format = 1
    public var macOS = ProcessInfo.processInfo.operatingSystemVersionString
    public var created = Date()
    public var app: AppInfo
    public var items: [FoundItem]
    public var roots: [String]
    public var files: [FileRecord]
    /// "uid:gid" for roots another user (usually root) owned, so restore can hand them back.
    public var owners: [String: String]?
    public init(app: AppInfo, items: [FoundItem], roots: [String], files: [FileRecord], owners: [String: String]? = nil) {
        self.app = app; self.items = items; self.roots = roots; self.files = files; self.owners = owners
    }
}

public enum Walker {
    public static func isSystemManaged(_ name: String) -> Bool { name.hasPrefix(".com.apple.containermanagerd") }

    public static func records(under root: String, strippingPrefix prefix: String = "") -> [FileRecord] {
        var out: [FileRecord] = []
        func visit(_ p: String) {
            var st = stat()
            guard lstat(p, &st) == 0 else { return }
            let t = st.st_mode & S_IFMT
            var r = FileRecord(path: prefix.isEmpty ? p : String(p.dropFirst(prefix.count)),
                               type: t == S_IFDIR ? "dir" : t == S_IFLNK ? "link" : "file",
                               mode: UInt16(st.st_mode & 0o7777), size: Int64(st.st_size),
                               mtime: Double(st.st_mtimespec.tv_sec), sha256: nil, link: nil, xattrs: xattrNames(p))
            if t == S_IFREG { r.sha256 = sha256(p) }
            if t == S_IFLNK { r.link = try? FileManager.default.destinationOfSymbolicLink(atPath: p) }
            out.append(r)
            if t == S_IFDIR, let kids = try? FileManager.default.contentsOfDirectory(atPath: p) {
                for k in kids.sorted() where !isSystemManaged(k) { visit(p + "/" + k) }
            }
        }
        visit(root)
        return out
    }

    public static func sha256(_ path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let d = try? h.read(upToCount: 1 << 20), !d.isEmpty { hasher.update(data: d) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func xattrNames(_ path: String) -> [String] {
        let n = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard n > 0 else { return [] }
        var buf = [CChar](repeating: 0, count: n)
        guard listxattr(path, &buf, n, XATTR_NOFOLLOW) == n else { return [] }
        return buf.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            .filter { $0 != "com.apple.provenance" && $0 != "com.apple.macl" }.sorted()
    }

    public struct Diff: Sendable {
        public var missing: [String] = []
        public var changed: [String] = []
        public var checked = 0
        public var clean: Bool { missing.isEmpty && changed.isEmpty }
    }

    public static func compare(_ m: Manifest, root: String, ignoreMtimeUnder: [String] = []) -> Diff {
        var d = Diff()
        var have: [String: FileRecord] = [:]
        for r in m.roots { for f in records(under: root + r, strippingPrefix: root) { have[f.path] = f } }
        for want in m.files {
            d.checked += 1
            guard let got = have[want.path] else { d.missing.append(want.path); continue }
            let mtimeOK = got.mtime == want.mtime || want.type != "file" || ignoreMtimeUnder.contains(where: { want.path.hasPrefix($0) })
            if got.type != want.type || got.sha256 != want.sha256 || got.mode != want.mode || got.link != want.link || got.xattrs != want.xattrs || !mtimeOK {
                d.changed.append(want.path)
            }
        }
        return d
    }
}
