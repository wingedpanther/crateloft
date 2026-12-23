import Foundation
@preconcurrency import AppleArchive
import CryptoKit
import System

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    let total: Int
    let report: @Sendable (Double) -> Void
    init(total: Int, report: @escaping @Sendable (Double) -> Void) { self.total = max(total, 1); self.report = report }
    func tick() {
        lock.lock(); n += 1; let v = n; lock.unlock()
        if v % 25 == 0 || v == total { report(min(1, Double(v) / Double(total))) }
    }
}

public enum Archiver {
    nonisolated(unsafe) static let keys = ArchiveHeader.FieldKeySet("TYP,PAT,LNK,DEV,DAT,UID,GID,MOD,FLG,MTM,BTM,CTM,XAT,ACL,SH2")!
    public static let manifestName = ".crateloft/manifest.json"
    /// Archives made before the rename keep their manifest here.
    public static let legacyManifestName = ".tuck/manifest.json"

    public static func pack(_ m: Manifest, to out: String, key: SymmetricKey, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("crateloft-\(UUID().uuidString).noindex")
        try fm.createDirectory(at: tmp.appendingPathComponent(".crateloft"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try enc.encode(m).write(to: tmp.appendingPathComponent(manifestName))

        let partial = out + ".partial"
        try? fm.removeItem(atPath: partial)
        guard let file = ArchiveByteStream.fileStream(path: FilePath(partial), mode: .writeOnly, options: [.create, .truncate],
                                                      permissions: FilePermissions(rawValue: 0o600)) else { throw CrateloftError("Couldn't create the archive file.") }
        let ctx = ArchiveEncryptionContext(profile: .hkdf_sha256_aesctr_hmac__symmetric__none, compressionAlgorithm: .lzfse)
        try ctx.setSymmetricKey(key)
        guard let crypt = ArchiveByteStream.encryptionStream(writingTo: file, encryptionContext: ctx),
              let encoder = ArchiveStream.encodeStream(writingTo: crypt) else { try? file.close(); throw CrateloftError("Couldn't start encryption.") }
        let counter = Counter(total: m.files.count + 2, report: progress)
        do {
            try encoder.writeDirectoryContents(archiveFrom: FilePath(tmp.path), path: FilePath(".crateloft"), keySet: keys)
            for root in m.roots {
                let rel = String(root.dropFirst())
                var isDir: ObjCBool = false
                fm.fileExists(atPath: root, isDirectory: &isDir)
                if isDir.boolValue {
                    try encoder.writeDirectoryContents(archiveFrom: "/", path: FilePath(rel), keySet: keys, selectUsing: { msg, path, _ in
                        if msg == .searchExclude, Walker.isSystemManaged(path.lastComponent?.string ?? "") { return .skip }
                        if msg == .encodeWriting { counter.tick() }
                        return .ok
                    })
                } else {
                    let parent = FilePath((rel as NSString).deletingLastPathComponent), target = FilePath(rel)
                    try encoder.writeDirectoryContents(archiveFrom: "/", path: parent, keySet: keys, selectUsing: { msg, path, _ in
                        if msg == .searchPruneDirectory { return path == parent ? .ok : .skip }
                        if msg == .searchExclude { return (path == target || path == parent) ? .ok : .skip }
                        if msg == .encodeWriting { counter.tick() }
                        return .ok
                    })
                }
            }
            try encoder.close(); try crypt.close(); try file.close()
        } catch {
            try? encoder.close(); try? crypt.close(); try? file.close(); try? fm.removeItem(atPath: partial)
            throw CrateloftError("Packing failed: \(error)")
        }
        try? fm.removeItem(atPath: out)
        try fm.moveItem(atPath: partial, toPath: out)
    }

    public static func extract(_ archive: String, to dest: String, key: SymmetricKey, total: Int = 0, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws {
        guard let file = ArchiveByteStream.fileStream(path: FilePath(archive), mode: .readOnly, options: [],
                                                      permissions: FilePermissions(rawValue: 0o600)) else { throw CrateloftError("The archive couldn't be opened. Is its drive connected?") }
        defer { try? file.close() }
        guard let ctx = ArchiveEncryptionContext(from: file) else { throw CrateloftError("This file isn't a Crateloft archive.") }
        try ctx.setSymmetricKey(key)
        guard let plain = ArchiveByteStream.decryptionStream(readingFrom: file, encryptionContext: ctx),
              let decoder = ArchiveStream.decodeStream(readingFrom: plain) else { throw CrateloftError("The archive couldn't be unlocked with this Mac's key.") }
        defer { try? decoder.close(); try? plain.close() }
        try FileManager.default.createDirectory(atPath: dest, withIntermediateDirectories: true)
        let counter = Counter(total: total, report: progress)
        guard let sink = ArchiveStream.extractStream(extractingTo: FilePath(dest), selectUsing: { msg, _, _ in
            if msg == .extractEnd { counter.tick() }
            return .ok
        }, flags: [.ignoreOperationNotPermitted]) else { throw CrateloftError("Couldn't unpack.") }
        defer { try? sink.close() }
        do { _ = try ArchiveStream.process(readingFrom: decoder, writingTo: sink) }
        catch { throw CrateloftError("The archive is damaged or was changed, so Crateloft stopped before putting anything back.") }
    }

    /// Reads the whole archive back without unpacking it. The decryption stream authenticates every
    /// byte it reads, and each file's header carries the SHA-256 taken while packing, so comparing
    /// headers to the manifest checks the archive without needing room for a second copy.
    public static func verify(_ archive: String, against m: Manifest, key: SymmetricKey,
                              progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> Walker.Diff {
        guard let file = ArchiveByteStream.fileStream(path: FilePath(archive), mode: .readOnly, options: [],
                                                      permissions: FilePermissions(rawValue: 0o600)) else { throw CrateloftError("The archive couldn't be opened.") }
        defer { try? file.close() }
        guard let ctx = ArchiveEncryptionContext(from: file) else { throw CrateloftError("This file isn't a Crateloft archive.") }
        try ctx.setSymmetricKey(key)
        guard let plain = ArchiveByteStream.decryptionStream(readingFrom: file, encryptionContext: ctx),
              let decoder = ArchiveStream.decodeStream(readingFrom: plain) else { throw CrateloftError("The archive couldn't be unlocked with this Mac's key.") }
        defer { try? decoder.close(); try? plain.close() }
        var want = Dictionary(m.files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var d = Walker.Diff()
        let counter = Counter(total: m.files.count, report: progress)
        do {
            while let h = try decoder.readHeader() {
                guard case .string(_, let pat)? = h.field(forKey: ArchiveHeader.FieldKey("PAT")),
                      let w = want.removeValue(forKey: "/" + pat) else { continue }
                d.checked += 1; counter.tick()
                var type = "", mode: UInt16 = 0, sha: String?, link: String?, size: Int64 = 0
                if case .uint(_, let t)? = h.field(forKey: ArchiveHeader.FieldKey("TYP")) {
                    type = t == UInt64(UInt8(ascii: "D")) ? "dir" : t == UInt64(UInt8(ascii: "L")) ? "link" : "file"
                }
                if case .uint(_, let v)? = h.field(forKey: ArchiveHeader.FieldKey("MOD")) { mode = UInt16(v & 0o7777) }
                if case .hash(_, _, let v)? = h.field(forKey: ArchiveHeader.FieldKey("SH2")) { sha = v.map { String(format: "%02x", $0) }.joined() }
                if case .string(_, let v)? = h.field(forKey: ArchiveHeader.FieldKey("LNK")) { link = v }
                if case .blob(_, let n, _)? = h.field(forKey: ArchiveHeader.FieldKey("DAT")) { size = Int64(n) }
                let fileOK = w.type != "file" || (sha == w.sha256 && size == w.size)
                if type != w.type || mode != w.mode || link != w.link || !fileOK { d.changed.append(w.path) }
            }
        } catch {
            throw CrateloftError("The archive is damaged, so Crateloft kept the originals.")
        }
        d.missing = Array(want.keys).sorted()
        return d
    }

    public static func readManifest(root: String) throws -> Manifest {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let path = [manifestName, legacyManifestName].map { root + "/" + $0 }.first { FileManager.default.fileExists(atPath: $0) } ?? root + "/" + manifestName
        return try d.decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    }
}
